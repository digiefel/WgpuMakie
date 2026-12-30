# # Plots that something shows through, in space
#
# A piece that something shows through mixes its color with what the frame has already, so what lies behind it has to come first. In a 2D axis, what is
# drawn later lies in front, so the order of drawing is right already. In space it depends on the camera. So there the graphics card sorts the pieces for
# each frame, and draws them from the farthest to the nearest:
#
#     ┌──────────────────┐   ┌───────────────────────────┐   ┌─────────────────────┐   ┌───────────────────────────┐
#     │ draw all plots   │   │ how far away is each      │   │ sort the pieces of  │   │ draw them, the farthest   │
#     │ that hide what   │   │ piece of the other plots? │──▶│ all these plots     │──▶│ first, where nothing      │
#     │ is behind them   │   │ (`distances.wgsl`)        │   │ (`order.wgsl`)      │   │ nearer hides them         │
#     └────────┬─────────┘   └───────────────────────────┘   └─────────────────────┘   └───────────────────────────┘
#              └────────────────────────────────────────────────────────────────────────────────▲
#
# A piece is a marker, a letter, a segment of a line, a triangle, one of the meshes of a mesh scatter plot, or a volume. Its middle says how far away it is.
# So two large triangles that cross each other are still drawn one after the other. Each mesh of a mesh scatter plot is drawn
# twice, first the sides that face away from the user and then the others. A small sphere is drawn once, with both sides: see `meshes.wgsl`. These pieces don't write their depth,
# because they hide nothing. Large plots are drawn in the opposite order: see "From the nearest piece on" below.
#
# Each kind of plot has its own shader, and the graphics card can only draw the pieces of one plot at a time. So if a scene has several such plots, the space
# between their nearest and their farthest piece is cut into slices:
#
#     far ──────────────────────────────────────────────────▶ near
#     │ slice 1             │ slice 2             │ slice 3   …
#     │ plot A, then plot B │ plot A, then plot B │ plot A, then plot B
#
# Up to 4 plots have 64 slices, and more plots have fewer. The core writes a draw command for each plot in each slice, and the graphics card fills in how many
# pieces it has.
#
# Meshes, surfaces, volumes and polygons with Makie's `transparency = true` are not sorted: see `draw_transparent!` in `frame.jl`.
#
# If all plots have one and the same color, each order gives the same frame, so they are drawn as they come. An example are lines of one color.
#
# Sorting takes 8 bytes for each piece, and happens only after the camera or one of the plots has changed.

# The most pieces and plots that `order.wgsl` can sort. The plots of a scene with more are drawn as they come.
const MOST_ORDERED, MOST_ORDERED_PLOTS = 1 << 24, 256
const MOST_SLICE_BITS, DIGIT_BITS = 6, 8
const RUNS, ORDERED_AT_ONCE, STARTS_AND_COUNTS = 256, 4096, 260   # as in `order.wgsl`

# Find the plots in space that something shows through, and those that need an order.
function choose_order!(core::At{Core}, figure::At{Figure})
    used = 0
    for group in figure.groups
        plots = empty!(core.group_plots)
        is_deep = find_see_through!(core, figure, group, plots)
        needs_order = is_deep && has_part(core, ORDER_PART) && depends_on_order(core, figure, plots)
        used += needs_order
        needs_order && set_order!(core, figure, group, plots, used)
        for k in plots
            plot = figure.plots[k]
            ordering = needs_order ? used : 0
            plot.changed |= plot.see_through != is_deep || plot.ordering != ordering
            plot.see_through, plot.ordering = is_deep, ordering
        end
    end
    while length(core.orderings) > used
        ordering = core.orderings[length(core.orderings)]
        set_length!(core.orderings, length(core.orderings) - 1)
        drop_order!(core, ordering)
        give_back!(ordering.plots)
        give_back!(core.region, ordering)
    end
    return nothing
end

# Add the plots of a group that something shows through to `plots`. Returns whether one of them has several depths, or comes after one that is nearer. If
# all plots of the group are flat, as in a 2D axis, `draw!` in `frame.jl` sorts them by their depth.
function find_see_through!(core::At{Core}, figure::At{Figure}, group::Group, plots::List{Int})
    is_deep, are_flat, is_mixed, nearest = false, true, false, 1.0
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            is_in(group, scene, plot) || continue
            depth = flat_depth(scene, plot)
            are_flat &= depth >= 0 || !is_drawn(core, scene, plot)
            if !is_drawn(core, scene, plot) || plot.opaque && !plot.transparency || sums(plot) || KINDS[plot.kind].pieces == EACH_STRING
                leave_order!(plot)
                continue
            end
            push!(plots, k)
            is_deep |= depth < 0
            is_mixed |= depth > nearest + 1.0e-7
            nearest = min(nearest, depth)
        end
    end
    return is_deep || is_mixed && !are_flat
end

# Draw a plot without an ordering. Its ordering may soon belong to other plots, so this holds for a plot that is not on the screen too.
function leave_order!(plot::At{Plot})
    plot.changed |= plot.see_through || plot.ordering > 0
    plot.ordering > 0 && (plot.way = ALL_PIECES)
    plot.see_through, plot.ordering = false, 0
    return nothing
end

# Whether the frame depends on the order in which the pieces of these plots are drawn, and they can be sorted.
function depends_on_order(core::At{Core}, figure::At{Figure}, plots::List{Int})
    count, same = 0, true
    for k in plots
        plot = figure.plots[k]
        ## Even a single mesh has a near and a far side.
        count += count_pieces(core, plot) * (KINDS[plot.kind].pieces == EACH_PLACE ? 2 : 1)
        same = same && has_one_color(plot) && color_of(plot) == color_of(figure.plots[plots[1]])
    end
    return !same && 1 < count <= MOST_ORDERED && length(plots) <= MOST_ORDERED_PLOTS
end
function has_one_color(plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    kind.pieces == ONE_BOX && return false
    return !has_array(plot, roles.color) && !has_array(plot, roles.colormap) && !has_array(plot, roles.presence) && !has_painter(plot) &&
        value_of(plot, kind, roles.shading) == 0 && value_of(plot, kind, roles.strokewidth) == 0 && value_of(plot, kind, roles.glowwidth) == 0
end
color_of(plot::At{Plot}) = (kind = KINDS[plot.kind]; (ntuple(i -> value_at(plot, kind.roles.color, i), Val(4)), value_of(plot, kind, kind.roles.presence)))

# Give these plots of a group the ordering `number`, with buffers for all of their pieces.
@noinline function set_order!(core::At{Core}, figure::At{Figure}, group::Group, plots::List{Int}, number::Int)
    list = core.commands
    length(core.orderings) < number && push!(core.orderings, new!(core.region, Ordering(core.region)))
    ordering = core.orderings[number]
    ## A plot with `overdraw` lies in front of all others, so it comes last in its slice.
    ranked = empty!(core.ranked)
    for (n, k) in enumerate(plots)
        push!(ranked, Ranked(figure.plots[k].overdraw, n, k))
    end
    take_sorted!(plots, core)
    key, count = mixed(address(figure) % UInt64, group.scene % UInt64), 0
    for k in plots
        plot = figure.plots[k]
        set_value!(plot, KINDS[plot.kind].roles.first_in_order, 1, Float32(count))
        count += count_pieces(core, plot)
        key = mixed(mixed(key, k % UInt64), count % UInt64)
    end
    key == ordering.key && return nothing
    ordering.key, ordering.scene, ordering.is_outdated = key, group.scene, true
    empty!(ordering.plots)
    foreach(k -> push!(ordering.plots, k), plots)
    count == ordering.count && return nothing
    drop_order!(core, ordering)
    ordering.count = count
    ordering.list, ordering.packed, ordering.distances, ordering.draws, ordering.places, ordering.group = ntuple(_ -> new_id!(core), Val(6))
    buffer!(list, ordering.list, 4 * (RUNS + count), STORAGE | CORNERS)
    buffer!(list, ordering.packed, 4 * count, STORAGE)
    buffer!(list, ordering.distances, 4 * (STARTS_AND_COUNTS + RUNS * cld(count, ORDERED_AT_ONCE)), STORAGE)
    buffer!(list, ordering.draws, 20 * RUNS, STORAGE | INDIRECT)
    buffer!(list, ordering.places, 4 * (4 + 2 * MOST_ORDERED_PLOTS), UNIFORM)
    group!(list, ordering.group, order_pipeline!(core), ordering.places, ordering.list, ordering.packed, ordering.distances, ordering.draws)
    return nothing
end
order_pipeline!(core::At{Core}) = shared_pipeline!(core, ORDER, ORDERED, ntuple(i -> Binding(i == 1 ? READS_UNIFORM : WRITES_BUFFER, COMPUTING), 5))
function drop_order!(core::At{Core}, ordering::At{Ordering})
    ordering.count == 0 && return nothing
    foreach(id -> drop_buffer!(core.commands, id), (ordering.list, ordering.packed, ordering.distances, ordering.draws, ordering.places))
    drop_group!(core.commands, ordering.group)
    ordering.count = 0
    return nothing
end

# How many bits of a piece's number say which plot it belongs to, and how many say in which slice it lies.
function bits_of(ordering::At{Ordering})
    plots, bits = length(ordering.plots), 0
    while 1 << bits < plots
        bits += 1
    end
    return bits, plots == 1 ? 0 : min(DIGIT_BITS - bits, MOST_SLICE_BITS)
end

# Sort the pieces of each group in which something changed or moved on the screen.
@noinline function sort_pieces!(core::At{Core})
    figure, list = core.figure, core.commands
    for ordering in core.orderings
        moved, changed = false, ordering.is_outdated
        for k in ordering.plots
            changed |= figure.plots[k].changed
            moved |= figure.scenes[figure.plots[k].scene].changed
        end
        changed || moved || continue
        changed && describe_order!(core, ordering)
        ordering.is_outdated = false
        compute!(list)
        for k in ordering.plots
            plot = figure.plots[k]
            kind = KINDS[plot.kind]
            dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, TESTS | MEASURES | features_of(core, plot) & CUT), plot.selection.test, cld(count_pieces(core, plot), TESTED))
        end
        blocks = cld(ordering.count, ORDERED_AT_ONCE)
        for (step, groups) in enumerate((blocks, 1, blocks, blocks, 1, blocks))
            dispatch!(list, order_pipeline!(core), ordering.group, groups, step)
        end
    end
    return nothing
end

# Write what `order.wgsl` has to know about the plots, and what is known of each draw command.
function describe_order!(core::At{Core}, ordering::At{Ordering})
    figure, words = core.figure, empty!(core.resources)
    plot_bits, slice_bits = bits_of(ordering)
    push!(words, ordering.count % UInt32, UInt32(ordering.layers > 0), plot_bits % UInt32, slice_bits % UInt32)
    first = 0
    for k in ordering.plots
        push!(words, first % UInt32)
        first += count_pieces(core, figure.plots[k])
    end
    while length(words) < 4 + MOST_ORDERED_PLOTS
        push!(words, first % UInt32)
    end
    for k in ordering.plots
        plot = figure.plots[k]
        kind = KINDS[plot.kind]
        push!(words, kind.pieces == EACH_FACE ? UInt32(0) : has_triangles(core, plot, kind) ? UInt32(1) : features_of(core, plot) & COUNTS != 0 ? square_after(plot) % UInt32 : typemax(UInt32))
    end
    while length(words) < 4 + 2 * MOST_ORDERED_PLOTS
        push!(words, UInt32(0))
    end
    write_words!(core.commands, ordering.places, words)
    set_all!(empty!(words), 0, 5 * RUNS)
    for run in 1:count_runs(ordering)
        digit, k = run_of(ordering, run)
        plot = figure.plots[k]
        KINDS[plot.kind].pieces == EACH_FACE || (words[5 * digit + 1] = corners_of(core, plot, KINDS[plot.kind]) % UInt32)
    end
    write_words!(core.commands, ordering.draws, words)
    return nothing
end

# The runs of an ordering, a plot in a slice each, in the order of drawing. `run_of` returns the first upper digit of the pieces in a run, and the number of the plot.
count_runs(ordering::At{Ordering}) = length(ordering.plots) << bits_of(ordering)[2]
function run_of(ordering::At{Ordering}, run::Int)
    plot_bits, slice_bits = bits_of(ordering)
    count = length(ordering.plots)
    ## If the nearest piece comes first, `order.wgsl` turns round the bits of the digits.
    is_backwards = ordering.layers > 0
    is_backwards && (run = count_runs(ordering) + 1 - run)
    slice, n = (run - 1) ÷ count, (run - 1) % count
    digits = 1 << (DIGIT_BITS - plot_bits - slice_bits)
    digit = ((slice << plot_bits) + n) * digits
    return is_backwards ? 256 - digits - digit : digit, ordering.plots[n + 1]
end

# ## From the nearest piece on
#
# In a dense plot, hundreds of pieces can lie on a pixel, but behind the nearest ones nothing shows through any more. So a large plot is drawn in the
# opposite order, the nearest piece first and each other one under it. Every pixel has a counter, and once it is at 0, the graphics card skips the pixel.
# "Plots from the newest piece on" in `large.jl` explains this for 2D plots, whose newest piece is the nearest.
#
# The pieces go on a texture of their own, which then covers the frame. In space, something opaque can lie between them. So the texture has depths too,
# which it takes from the frame after everything opaque is there:
#
#     ┌──────────────────┐ depths  ┌────────────────────────────────┐ colors  ┌─────────────────────┐
#     │ draw all plots   │────────▶│ draw the pieces, the nearest   │────────▶│ put the texture     │
#     │ that hide what   │         │ first, where nothing opaque is │         │ onto the frame      │
#     │ is behind them   │         │ nearer and the counter isn't 0 │         │ (`newest.wgsl`)     │
#     └──────────────────┘         └────────────────────────────────┘         └─────────────────────┘
#
# Milliseconds for a frame of 2560 x 1440 pixels with an M1 Pro, for circles with the opacity 0.3 in a cloud, while the camera turns:
#
#                                        the farthest first    the nearest first
#     40,000 circles of 12 pixels               8                    1.1
#     100,000 of 9 pixels                       6.6                  1.9
#     1,000,000 of 3 pixels                    26                   10.4
#     1,000,000 of 9 pixels                    74                   11.8
#
# The texture takes 12 bytes for each pixel, so small plots stay in the other order.

# The fewest markers, segments and small spheres that are drawn in this way.
const FEWEST_NEAREST_FIRST = 20_000
# How many pieces of a mesh or a surface with an unknown opacity a pixel shows at most.
const MOST_SIDES = 64

goes_nearest_first(core::At{Core}, plot::At{Plot}) = plot.ordering > 0 && core.orderings[plot.ordering].layers > 0
# Choose the order of the pieces for each ordering.
@noinline function choose_nearest_first!(core::At{Core}, figure::At{Figure})
    is_used = false
    for ordering in core.orderings
        layers = layers_from_nearest(core, figure, ordering)
        is_used |= layers > 0
        layers == ordering.layers && continue
        ordering.layers, ordering.is_outdated = layers, true
        foreach(k -> (figure.plots[k].changed = true), ordering.plots)
    end
    list, size = core.commands, is_used ? core.size : (0, 0)
    size == core.deep_size && return nothing
    core.deep_size, core.has_deep_group, core.has_deep_over_group = size, false, false
    if is_used
        texture!(list, DEEP_COLORS, size..., RGBA16; usage = ATTACHMENT | TEXTURE_BINDING | ONE_FRAME)
        texture!(list, DEEP_COUNTERS, size..., DEPTH24_STENCIL8; usage = ATTACHMENT | ONE_FRAME)
    else
        drop_texture!(list, DEEP_COLORS)
        drop_texture!(list, DEEP_COUNTERS)
        foreach(id -> drop_group!(list, id), (DEEP_GROUP, DEEP_OVER_GROUP, DEPTHS_GROUP))
    end
    return nothing
end
# After how many pieces a pixel needs no more of them, or 0 if the plots are small or their opacity isn't known.
function layers_from_nearest(core::At{Core}, figure::At{Figure}, ordering::At{Ordering})
    most, others, large = 0, 0, 0
    for k in ordering.plots
        plot = figure.plots[k]
        kind, count = KINDS[plot.kind], count_pieces(core, plot)
        if kind.pieces in (EACH_FACE, ONE_BOX)
            others = min(others + count, MOST_SIDES)
            continue
        end
        layers = most_layers(core, plot)
        layers > 255 && (layers = count)
        layers > 255 && return 0
        most = max(most, layers)
        (kind.pieces != EACH_PLACE || plot.are_small_balls) && (large += count)
    end
    return large >= (core.fewest_pieces > 0 ? core.fewest_pieces : FEWEST_NEAREST_FIRST) && most + others <= 255 ? most + others : 0
end

# Draw the pieces on their texture. With `takes_depths`, they stay behind what the frame has already.
@noinline function draw_nearest_first!(core::At{Core}, ordering::At{Ordering}, takes_depths::Bool)
    list = core.commands
    render!(list, Attachment(DEEP_COLORS, true, (0.0f0, 0.0f0, 0.0f0, 0.0f0)); depth = DEEP_COUNTERS, far = ordering.layers)
    if takes_depths
        viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
        draw!(list, deep_pipeline!(core, SECOND), DEPTHS_GROUP, 3)
    end
    draw_runs!(core, ordering)
    viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
    draw!(list, marking_pipeline!(core, false, DEEP_FORMAT), NO_GROUP, 3)
    return nothing
end
const DEEP_FORMAT = DEPTH24_STENCIL8
# Draws the depths of the frame on the texture with the feature `SECOND`, and with `THIRD` the texture onto a frame that has other plots.
function deep_pipeline!(core::At{Core}, step::Features)
    key = UInt64(UNDER | DEPTH | step | sampled(core))
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), NEWEST, step | sampled(core))
    depths = Binding(core.samples > 1 ? READS_DEPTH_SAMPLES : READS_DEPTH, FRAGMENT)
    if step == SECOND
        pipeline!(core.commands, id, core.shader, (depths,); targets = (Target(RGBA16, UNDERLIE),), topology = TRIANGLES, depth = Depth(DEEP_FORMAT, ALWAYS, true))
    else
        pipeline!(core.commands, id, core.shader, (Binding(READS_TEXTURE, FRAGMENT),); targets = (Target(SCREEN_FORMAT, LEAVE_ALONE),), topology = TRIANGLES, samples = core.samples)
    end
    return id
end

# The number of the ordering of a group, or 0.
function find_order(core::At{Core}, group::Group)
    figure = core.figure
    for (n, ordering) in enumerate(core.orderings)
        plot = figure.plots[ordering.plots[1]]
        ordering.scene == group.scene && is_in(group, figure.scenes[plot.scene], plot) && return n
    end
    return 0
end
# Whether the group has plots without an ordering.
function has_others(core::At{Core}, group::Group)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            plot.ordering == 0 && is_in(group, scene, plot) && is_drawn(core, scene, plot) && return true
        end
    end
    return false
end

# Draw the plots of a group that something shows through, after all others. If the group `is_split`, that needs another pass.
function draw_see_through!(core::At{Core}, group::Group, number::Int, is_split::Bool)
    list = core.commands
    number == 0 && return draw!(core, group, SEE_THROUGH_PASS)
    ordering = core.orderings[number]
    ordering.layers == 0 && return draw_runs!(core, ordering)
    if is_split
        if !core.has_deep_over_group
            group!(list, DEPTHS_GROUP, deep_pipeline!(core, SECOND), Level(PICTURE_DEPTHS, 0))
            group!(list, DEEP_OVER_GROUP, deep_pipeline!(core, THIRD), Level(DEEP_COLORS, 0))
            core.has_deep_over_group = true
        end
        draw_nearest_first!(core, ordering, true)
        render!(list, Attachment(frame_colors(core), false, (0.0f0, 0.0f0, 0.0f0, 0.0f0)))
        viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
        draw!(list, deep_pipeline!(core, THIRD), DEEP_OVER_GROUP, 3)
        return nothing
    end
    core.has_deep_group || group!(list, DEEP_GROUP, newest_pipeline!(core), Level(DEEP_COLORS, 0))
    core.has_deep_group = true
    viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
    draw!(list, newest_pipeline!(core), DEEP_GROUP, 3)
    return nothing
end
@noinline function draw_runs!(core::At{Core}, ordering::At{Ordering})
    figure, list, before = core.figure, core.commands, 0
    for run in 1:count_runs(ordering)
        digit, k = run_of(ordering, run)
        plot = figure.plots[k]
        plot.scene == before || viewport!(core, figure.scenes[plot.scene])
        before = plot.scene
        kind = KINDS[plot.kind]
        start_run!(list, ordering.list, digit)
        if has_triangles(core, plot, kind)
            draw_indexed_indirect!(list, plot.pipeline, plot.group, array_of(core, plot, kind.roles.faces).buffer, ordering.draws, 20 * digit)
        else
            draw_indirect!(list, plot.pipeline, plot.group, ordering.draws, 20 * digit)
        end
    end
    return nothing
end

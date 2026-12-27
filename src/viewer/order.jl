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
# twice, first the sides that face away from the user and then the others. A small sphere is drawn once, with both sides: see `meshes.wgsl`. These pieces don't write their depth, because they hide nothing.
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
# If all plots have one and the same color, each order gives the same frame, so they are drawn as they come. An example are the grid lines of an `Axis3`.
#
# Sorting takes 8 bytes for each piece, and happens only after the camera or one of the plots has changed.

# The most pieces and plots that `order.wgsl` can sort. The plots of a scene with more are drawn as they come.
const MOST_ORDERED, MOST_ORDERED_PLOTS = 1 << 24, 256
const MOST_SLICE_BITS, DIGIT_BITS = 6, 8
# The fewest pieces for which the graphics card looks for the depth where a pixel needs no more: see "Where to stop".
const FEWEST_COUNTED = 20_000
const RUNS, ORDERED_AT_ONCE, STARTS_AND_COUNTS = 256, 4096, 260   # as in `order.wgsl`

# Find the plots in space that something shows through, and those that need an order.
function choose_order!(core::At{Core}, figure::At{Figure})
    used = 0
    for group in figure.groups
        plots = empty!(core.group_plots)
        ## Whether a plot has several depths, or comes after one that is nearer. In a 2D axis, Makie's order is right already.
        is_deep, nearest = false, 1.0
        for i in figure.order
            scene = figure.scenes[i]
            scene.group == group.scene || continue
            for k in scene.plots
                plot = figure.plots[k]
                is_in(group, scene, plot) || continue
                if !is_drawn(core, scene, plot) || plot.opaque || KINDS[plot.kind].pieces == EACH_STRING
                    leave_order!(plot)
                    continue
                end
                push!(plots, k)
                depth = flat_depth(scene, plot)
                is_deep = is_deep || depth < 0 || depth > nearest + 1.0e-7
                nearest = min(nearest, depth)
            end
        end
        needs_order = is_deep && depends_on_order(core, figure, plots)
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
function set_order!(core::At{Core}, figure::At{Figure}, group::Group, plots::List{Int}, number::Int)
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
    buffer!(list, ordering.list, 4 * (RUNS + 1 + count + bit_words(count)), STORAGE)
    buffer!(list, ordering.packed, 4 * count, STORAGE)
    buffer!(list, ordering.distances, 4 * (STARTS_AND_COUNTS + RUNS * cld(count, ORDERED_AT_ONCE)), STORAGE)
    buffer!(list, ordering.draws, 20 * RUNS, STORAGE | INDIRECT)
    buffer!(list, ordering.places, 4 * (4 + 2 * MOST_ORDERED_PLOTS), UNIFORM)
    group!(list, ordering.group, order_pipeline!(core), ordering.places, ordering.list, ordering.packed, ordering.distances, ordering.draws)
    return nothing
end
# Enough words for a bit of each piece, where each plot begins with a new word.
bit_words(count::Int) = cld(count, 32) + MOST_ORDERED_PLOTS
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
function sort_pieces!(core::At{Core})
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
        core.was_sorted = true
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
    push!(words, ordering.count % UInt32, cld(ordering.count, ORDERED_AT_ONCE) % UInt32, plot_bits % UInt32, slice_bits % UInt32)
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
        push!(words, kind.pieces == EACH_FACE ? UInt32(0) : has_triangles(core, plot, kind) ? UInt32(2) : UInt32(1))
    end
    while length(words) < 4 + 2 * MOST_ORDERED_PLOTS
        push!(words, UInt32(0))
    end
    write_words!(core.commands, ordering.places, words)
    set_all!(empty!(words), 0, 5 * RUNS)
    for run in 1:count_runs(ordering)
        digit, k = run_of(ordering, run)
        plot = figure.plots[k]
        kind, at = KINDS[plot.kind], 5 * digit
        ## The number of the run goes to the shader in the upper bits of the numbers of the corners: see `own_corner` in `common.wgsl`.
        upper = kind.pieces == ONE_BOX ? UInt32(0) : (digit << 22) % UInt32
        kind.pieces == EACH_FACE && continue
        words[at + 1] = corners_of(core, plot, kind) % UInt32
        words[at + (has_triangles(core, plot, kind) ? 4 : 3)] = upper
    end
    write_words!(core.commands, ordering.draws, words)
    return nothing
end

# The runs of an ordering, a plot in a slice each. `run_of` returns the first upper digit of the pieces in a run, and the number of the plot.
count_runs(ordering::At{Ordering}) = length(ordering.plots) << bits_of(ordering)[2]
function run_of(ordering::At{Ordering}, run::Int)
    plot_bits, slice_bits = bits_of(ordering)
    count = length(ordering.plots)
    slice, n = (run - 1) ÷ count, (run - 1) % count
    return ((slice << plot_bits) + n) << (DIGIT_BITS - plot_bits - slice_bits), ordering.plots[n + 1]
end

# ## Where to stop
#
# In a dense plot, hundreds of pieces can lie on a pixel, but after the nearest ones nothing shows through any more. So before the graphics card draws a
# large plot, it draws the pieces once without a color, from the nearest to the farthest. Each pixel counts them and keeps the depth of the last one that
# it needs. Then that depth becomes the depth of the frame, as if something opaque lay there, and the graphics card skips all pieces behind it:
#
#     opacity 0.5, 9 layers     nearest ─▶ 1  2  3  4  5  6  7  8  9 │ 10  11  12  …
#                                                                    └── nothing of these is drawn
#
# A piece counts only where it surely covers the pixel, so a circle counts as the square inside it. Meshes, triangles, lines and
# markers with holes don't count, but what lies behind that depth is left out of them too.
#
# Even a piece that lies behind that depth everywhere takes time, because the graphics card first finds its corners and its pixels. So `farthest.wgsl` and
# `hidden.wgsl` find these pieces, as they do for a large opaque plot, and the shader of the plot leaves them out. The answer is a bit for each
# piece, after the numbers of the pieces in `list`:
#
#     list     where the runs begin     pieces, the farthest first     bits of plot A     bits of plot B
#              257 words                a word each                    32 to a word       32 to a word
#
# All this happens only when the pieces are sorted again.

# The pieces that a pixel takes let at most 1/400 of the light through.
const MOST_LIGHT = 6.0f0
# How many pieces with these opacities a pixel needs, or 0 if it isn't known, or more than a counter can count.
function layers_needed(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    opacity = value_of(plot, kind, roles.faintest) * value_of(plot, kind, roles.presence)
    opacity >= 1 && return 2
    return opacity * 250 > MOST_LIGHT ? 2 + unsafe_trunc(Int, MOST_LIGHT / opacity) : 0
end
function can_count(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    plot.way == FARTHEST_FIRST && !plot.overdraw && !has_painter(plot) && !has_array(plot, roles.presence) || return false
    features = features_of(core, plot)
    kind.pieces == EACH_POINT || return false
    is_plain = kind.pieces == EACH_POINT ? value_of(plot, kind, roles.shape) != 3 && features & (PICTURE | WRITTEN) == 0 : features & BALL != 0
    return is_plain && layers_needed(core, plot) > 0
end
is_counted(core::At{Core}, plot::At{Plot}) = plot.ordering > 0 && core.orderings[plot.ordering].is_counted && can_count(core, plot)
counting_features(core::At{Core}, plot::At{Plot}) =
    ORDERED | COUNTS | UNDER | features_of(core, plot) & (CUT | VALUES | RIM)

# Find the orderings that are worth it. The scenes of two of them can't lie over each other, because their pieces would count together.
function choose_counted!(core::At{Core}, figure::At{Figure})
    for ordering in core.orderings
        before, ordering.is_counted = ordering.is_counted, false
        count = 0
        for k in ordering.plots
            plot = figure.plots[k]
            can_count(core, plot) || continue
            count += count_pieces(core, plot)
        end
        ordering.is_counted = count >= (core.fewest_pieces > 0 ? core.fewest_pieces : FEWEST_COUNTED) && !is_over_another(core, ordering)
        words = bit_words(ordering.count)
        for k in ordering.plots
            plot = figure.plots[k]
            plot.changed |= ordering.is_counted != before
            set_value!(plot, KINDS[plot.kind].roles.first_in_order, 2, 0.0f0)
            words -= cld(count_pieces(core, plot), 32)
        end
        ordering.is_counted && make_farthest!(core, figure, empty!(core.group_plots))
    end
    return nothing
end

# Find the depth behind which each pixel needs no more pieces, and the pieces that lie behind it everywhere.
function count_near_pieces!(core::At{Core})
    figure, list, layers, made_for = core.figure, core.commands, 0, core.farthest_made % UInt64
    for ordering in core.orderings
        ordering.is_counted || continue
        made_for = mixed(made_for, ordering.list % UInt64)
        for k in ordering.plots
            is_counted(core, figure.plots[k]) && (layers = max(layers, min(cld(4 * min(most_layers(core, figure.plots[k]), 255), 3), 255)))
        end
    end
    made_for = mixed(made_for, layers % UInt64)
    made_for == core.covered_for && !core.was_sorted && return nothing
    core.covered_for, core.was_sorted = made_for, false
    size = layers > 0 ? core.size : (0, 0)
    if size != core.covered_size
        core.covered_size = size
        if layers == 0
            drop_texture!(list, NEWEST_COLORS)
            drop_texture!(list, NEWEST_COUNTERS)
            drop_group!(list, NEWEST_GROUP)
        else
            texture!(list, NEWEST_COLORS, size..., RGBA16; usage = ATTACHMENT | TEXTURE_BINDING)
            texture!(list, NEWEST_COUNTERS, size..., STENCIL8)
            group!(list, NEWEST_GROUP, newest_pipeline!(core), Level(NEWEST_COLORS, 0))
        end
    end
    layers == 0 && return nothing
    render!(list, Attachment(NEWEST_COLORS, NOTHING, true, (0.0f0, 0.0f0, 0.0f0, 0.0f0)); depth = NEWEST_COUNTERS, far = layers)
    for ordering in core.orderings
        ordering.is_counted || continue
        before = 0
        for run in count_runs(ordering):-1:1
            digit, k = run_of(ordering, run)
            plot = figure.plots[k]
            is_counted(core, plot) || continue
            plot.scene == before || viewport!(core, figure.scenes[plot.scene])
            before = plot.scene
            draw_indirect!(list, pipeline_for!(core, plot, KINDS[plot.kind], KINDS[plot.kind].shader, counting_features(core, plot)), plot.selection.rest, ordering.draws, 20 * digit)
        end
    end
    viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
    ## A pixel that needs more pieces than there are takes all.
    draw!(list, marking_pipeline!(core, false), NO_GROUP, 3)
    return nothing
    compute!(list)
    dispatch!(list, farthest_pipeline!(core, COUNTS), COVERED_SQUARES, tiles(core)...)
    for ordering in core.orderings, k in ordering.plots
        plot = figure.plots[k]
        is_counted(core, plot) || continue
        kind = KINDS[plot.kind]
        dispatch!(list, pipeline_for!(core, plot, kind, kind.shader, TESTS | COUNTS | features_of(core, plot) & CUT), plot.selection.drop_group, cld(count_pieces(core, plot), TESTED))
    end
    return nothing
end
# Whether the scene of the ordering lies over that of an earlier one that counts its pieces.
function is_over_another(core::At{Core}, ordering::At{Ordering})
    own = shown_part(core, core.figure.scenes[core.figure.plots[ordering.plots[1]].scene])
    for other in core.orderings
        other == ordering && return false
        other.is_counted && !is_empty(overlap(own, shown_part(core, core.figure.scenes[core.figure.plots[other.plots[1]].scene]))) && return true
    end
    return false
end
# Draws the largest depth where a pixel needs more pieces if `needs_more`, or else copies the depths to the frame.
function covered_pipeline!(core::At{Core}, needs_more::Bool)
    key = UInt64(COUNTS | (needs_more ? FIRST : Features(0)))
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), COVERED, needs_more ? FIRST : Features(0))
    if needs_more
        pipeline!(core.commands, id, core.shader, (); targets = (), topology = TRIANGLES, depth = Depth(DEPTH24_STENCIL8, COUNTS_DEPTHS, true))
        group!(core.commands, NO_GROUP, id)
    else
        pipeline!(core.commands, id, core.shader, (Binding(READS_DEPTH, FRAGMENT),); targets = (Target(SCREEN_FORMAT, COVER),), topology = TRIANGLES, samples = 4,
            depth = Depth(DEPTH32, AS_NEAR, true))
    end
    return id
end

# Draw the plots of a group that something shows through, after all others.
function draw_see_through!(core::At{Core}, group::Group, area::Rectangle = (0, 0, core.size[1], core.size[2]))
    figure, list = core.figure, core.commands
    for ordering in core.orderings
        ordering.scene == group.scene && is_in(group, figure.scenes[figure.plots[ordering.plots[1]].scene], figure.plots[ordering.plots[1]]) || continue
        if ordering.is_counted
            viewport!(list, 0, 0, core.size..., area)
            draw!(list, newest_pipeline!(core), NEWEST_GROUP, 3)
            return nothing
        end
        before = 0
        for run in 1:count_runs(ordering)
            digit, k = run_of(ordering, run)
            plot = figure.plots[k]
            plot.scene == before || viewport!(core, figure.scenes[plot.scene], area)
            before = plot.scene
            kind = KINDS[plot.kind]
            if has_triangles(core, plot, kind)
                draw_indexed_indirect!(list, plot.pipeline, plot.group, array_of(core, plot, kind.roles.faces).buffer, ordering.draws, 20 * digit)
            else
                draw_indirect!(list, plot.pipeline, plot.group, ordering.draws, 20 * digit)
            end
        end
        return nothing
    end
    draw!(core, group, SEE_THROUGH_PASS, area)
    return nothing
end

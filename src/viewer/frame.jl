# # Drawing a frame
#
# `draw!` writes the commands for one frame of the figure. Its scenes come in *groups*: a block of the figure, such as an
# axis, with all scenes inside it. Each group starts with new depths, so that a block covers the ones before it. Within
# a group, the scenes come in the order of the tree, and the plots of a scene from the lowest to the highest:
#
#     clear ──▶ group 1: new depths, its plots ──▶ group 2: new depths, its plots ──▶ … ──▶ screen
#
# What changed since the last frame goes to the graphics card first. After a zoom that is the camera of one scene.

"""
Write the commands that draw the figure on the screen, `width` x `height` pixels with `px` pixels for each unit of the
figure, and return them. `state` says which figure, if the core holds several. The next call of `read!` or `draw!` starts a new list.
"""
draw!(core::At{Core}, width::Int, height::Int, px::Float32, state::Int = 1) = draw_figure!(core, core.states[state], width, height, px)
function draw_figure!(core::At{Core}, figure::At{Figure}, width::Int, height::Int, px::Float32, corner::NTuple{2, Float32} = upper_left(figure, height, px))
    open_list!(core)
    has_part(core, ANIMATION_PART) && start_animations!(core, figure)
    prepare!(core, figure, width, height, px, corner)
    make_frame!(core)
    core.newest_first ? draw_newest_first!(core) : draw_groups!(core)
    if core.smooths
        render!(core.commands, Attachment(SCREEN, true, (1.0f0, 1.0f0, 1.0f0, 1.0f0)))
        draw!(core.commands, smooth_pipeline!(core), SMOOTH_GROUP, 3)
    elseif !shows_at_end(core) && core.samples > 1
        render!(core.commands, Attachment(PICTURE_COLORS); shown = true)
    end
    finish!(core.commands)
    core.finished = true
    return core.commands
end

"""
Write the commands that give back the textures on which a frame is drawn, and those that `pick` reads. They have the size of the picture, and the next frame makes them again in no time. If the
figure is `out_of_sight`, also give back what the graphics card finds in the data for the frames, such as which pieces of a large plot are visible, and the arrays that
it can compute again. Then only the data from the host stays.
"""
function drop_frame!(core::At{Core}, out_of_sight::Bool)
    list = open_list!(core)
    textures = (PICTURE_COLORS, PICTURE_DEPTHS, SUM_COLORS, SUM_HIDES, NEWEST_COLORS, NEWEST_COUNTERS, DEEP_COLORS, DEEP_COUNTERS, PIECE_NUMBERS, PIECE_DEPTHS)
    foreach(id -> drop_texture!(list, id), textures)
    core.frame_size = core.sum_size = core.newest_size = core.deep_size = core.numbers_size = (0, 0)
    core.finished = true
    out_of_sight || return list
    drop_farthest!(core)
    if !is_playing(core)
        forget_between!(core)
        foreach(figure -> drop_computed!(core, figure), core.states)
        foreach(figure -> drop_spares!(core, figure), core.states)
    end
    for figure in core.states, plot in figure.plots
        forget_selection!(core, plot)
    end
    for ordering in core.orderings
        drop_order!(core, ordering)
        ordering.key = 0
    end
    return list
end

# Send what changed since the last frame to the graphics card.
function prepare!(core::At{Core}, figure::At{Figure}, width::Int, height::Int, px::Float32, corner::NTuple{2, Float32})
    list = open_list!(core)
    core.figure = figure
    if (core.size, core.px, core.corner) != ((width, height), px, corner)
        core.size, core.px, core.corner = (width, height), px, corner
        for state in core.states
            for scene in state.scenes
                scene.changed = true
            end
        end
    end
    figure.sorted || sort_parts!(core, figure)
    for i in figure.order
        update!(core, figure.scenes[i])
    end
    find_level_lines!(core, figure)
    core.newest_first = is_in_plane(core, figure)
    choose_smoothing!(core, figure)
    choose_order!(core, figure)
    choose_ways!(core, figure)
    has_part(core, ORDER_PART) && choose_nearest_first!(core, figure)
    for i in figure.order
        scene = figure.scenes[i]
        is_shown(core, scene) || continue
        for k in scene.plots
            plot = figure.plots[k]
            is_hidden_and_large(plot) ? forget_selection!(core, plot) : update!(core, plot)
        end
    end
    has_part(core, LARGE_PART) && core.farthest_size != (0, 0) && !needs_farthest(core, figure) && drop_farthest!(core)
    has_part(core, DASHES_PART) && measure_dashes!(core)
    has_part(core, LARGE_PART) && choose_points!(core)
    has_part(core, ORDER_PART) && sort_pieces!(core)
    if has_part(core, LARGE_PART)
        write_pixels!(core)
        plan_rounds!(core)
    end
    ## A scene outside of the picture keeps its changes until it comes into view, such as an item of a list that scrolls.
    for i in figure.order
        is_shown(core, figure.scenes[i]) || continue
        has_moved = figure.scenes[i].changed
        figure.scenes[i].changed = false
        for k in figure.scenes[i].plots
            plot = figure.plots[k]
            (has_moved || plot.changed) && core.nearest_of == plot.selection.bits && (core.nearest_of = NOTHING)
            plot.changed = is_hidden_and_large(plot)
        end
    end
    return nothing
end

# ## The order

# A block arranges its own scenes within 100 of its height: the background of an axis is at -100. So a scene that lies higher
# above its parent starts a group of its own, which is drawn after all blocks, such as an open menu. A plot of the figure
# itself that lies higher than that comes last of all, such as a tooltip.
const RAISED = 100

function sort_parts!(core::At{Core}, figure::At{Figure})
    for scene in figure.scenes
        empty!(scene.plots)
    end
    for (i, plot) in enumerate(figure.plots)
        plot.exists && push!(figure.scenes[plot.scene].plots, i)
    end
    ## `translate!` lifts a plot, and then the order in which the plots were added decides, as in the other backends.
    for scene in figure.scenes
        ranked = empty!(core.ranked)
        for i in scene.plots
            push!(ranked, Ranked(figure.plots[i].height, figure.plots[i].order, i))
        end
        take_sorted!(scene.plots, core)
    end
    for i in figure.order
        scene = figure.scenes[i]
        scene.group = group_of(figure, i)
        scene.changed = true
    end
    ranked = empty!(core.ranked)
    for i in figure.order
        z = figure.scenes[i].z
        figure.scenes[i].group == i && push!(ranked, Ranked(z > RAISED ? z : 0, 0, i))
        ## The negative number stands for the raised plots of the figure itself.
        figure.scenes[i].parent == 0 && push!(ranked, Ranked(Inf, 0, -i))
    end
    sort_list!(ranked, core.spare_ranked)
    empty!(figure.groups)
    for group in ranked
        push!(figure.groups, Group(abs(group.number), group.number < 0))
    end
    figure.sorted = true
    return nothing
end
# Give `plots` the plots of `core.ranked`, sorted.
function take_sorted!(plots::List{Int}, core::At{Core})
    sort_list!(core.ranked, core.spare_ranked)
    for (k, plot) in enumerate(core.ranked)
        plots[k] = plot.number
    end
    return nothing
end

# The scene that starts the group of scene `i`.
function group_of(figure::At{Figure}, i::Int)
    ## In a damaged message, scenes can be each other's parents.
    for _ in figure.scenes
        scene = figure.scenes[i]
        scene.parent == 0 && return i
        parent = figure.scenes[scene.parent]
        (parent.parent == 0 || scene.z - parent.z > RAISED) && return i
        i = scene.parent
    end
    return fault()
end

# ## Scenes

# A rectangle of the picture in whole pixels: its left and top edges, its width and its height.
const Rectangle = NTuple{4, Int}
whole(x::Float32) = unsafe_trunc(Int, round(x))
# Makie counts y from the lower edge of the figure.
function place(core::At{Core}, area::NTuple{4, Float32})
    x, y, width, height = area .* core.px
    h = max(whole(height), 1)
    left, below = core.corner
    return (whole(left + x), whole(core.size[2] - below - (y + h)), max(whole(width), 1), h)
end

# A picture can have another size than the figure. While the user drags the edge of a window, that lasts until Makie's new layout comes. Until
# then, the figure stays at the upper left, so that nothing in it moves:
#
#     window, not yet laid out anew           picture of a saved figure
#     ┌────────────┬───────┐                  ┌───┬────────────┬───┐
#     │   figure   │       │                  │   │   figure   │   │
#     ├────────────┘       │                  │   │            │   │
#     └────────────────────┘                  └───┴────────────┴───┘
#
# These functions say where the lower left corner of the figure is.
function upper_left(figure::At{Figure}, height::Int, px::Float32)
    below = height - figure.size[2] * px
    return (0.0f0, figure.size[2] == 0 || abs(below) < px ? 0.0f0 : below)
end
# A saved figure has no other layout, so it is as large as the picture allows, in the middle. Its scenes can reach beyond it, to the edges of the
# picture. Returns also how many pixels a unit of the figure has.
function middle(size::NTuple{2, Float32}, width::Int, height::Int)
    size = max.(size, 1.0f0)
    px = min(width / size[1], height / size[2])
    return px, (Float32.((width, height)) .- size .* px) ./ 2
end
on_screen(core::At{Core}, r::Rectangle) = overlap(r, (0, 0, core.size[1], core.size[2]))
function overlap(a::Rectangle, b::Rectangle)
    x, y = max(a[1], b[1]), max(a[2], b[2])
    return (x, y, min(a[1] + a[3], b[1] + b[3]) - x, min(a[2] + a[4], b[2] + b[4]) - y)
end
is_empty(r::Rectangle) = r[3] <= 0 || r[4] <= 0
# Whether anything of the scene is in the picture.
is_shown(core::At{Core}, scene::At{Scene}) = scene.visible && scene.shown[3] > 0 && scene.shown[4] > 0 && !is_empty(on_screen(core, place(core, scene.shown)))

function update!(core::At{Core}, scene::At{Scene})
    scene.changed && is_shown(core, scene) || return nothing
    whole_place = place(core, scene.area)
    seen = on_screen(core, whole_place)
    numbers = empty!(core.numbers)
    for i in 1:5
        append_matrix!(numbers, cut(camera(scene, i - 1), whole_place, seen))
    end
    for i in 1:5
        append_matrix!(numbers, inverse(cut(camera(scene, i - 1), whole_place, seen)))
    end
    push!(numbers, seen[3], seen[4], seen[1], seen[2], core.px)
    append_lights!(numbers, scene)
    send!(core, scene.uniform, numbers, !scene.made, SCENE_BYTES)
    scene.made = true
    return nothing
end

# A light has this many numbers, and a scene at most this many lights, as in `common.wgsl`.
const LIGHT, MOST_LIGHTS = 20, 64
const SCENE_BYTES = 4 * (10 * 16 + 12 + LIGHT * MOST_LIGHTS)

function append_lights!(numbers::List{Float32}, scene::At{Scene})
    count = min(length(scene.lights) ÷ LIGHT, MOST_LIGHTS)
    push!(numbers, count, 0, 0, scene.ambient..., 0)
    for i in 0:(count - 1)
        first = length(numbers)
        for k in 1:LIGHT
            push!(numbers, scene.lights[LIGHT * i + k])
        end
        ## A light that turns with the camera has a direction as the camera sees it.
        numbers[first + 4] == TURNS || continue
        view = times(inverse(map(Float64, scene.projection)), map(Float64, scene.projectionview))
        back = inverse(ntuple(@inline(k -> k in (4, 8, 12, 13, 14, 15) ? 0.0 : k == 16 ? 1.0 : view[k]), Val(16)))
        x, y, z = Float64(numbers[first + 9]), Float64(numbers[first + 10]), Float64(numbers[first + 11])
        turned = ntuple(@inline(k -> back[k] * x + back[k + 4] * y + back[k + 8] * z), Val(3))
        size = root(turned[1]^2 + turned[2]^2 + turned[3]^2)
        for k in 1:3
            numbers[first + 8 + k] = Float32(turned[k] / size)
        end
        numbers[first + 4] = 0
    end
    return nothing
end
const TURNS = -1
# The square root of a number that is not negative. That of Julia has an error for negative ones.
root(x::Float64) = Base.Math.sqrt_llvm(x)

# The camera of a space, with the numbers of `space` in `kinds.jl`: from its units to the picture.
@noinline function camera(scene::At{Scene}, space::Int)
    width, height = Float64(max(scene.area[3], 1.0f0)), Float64(max(scene.area[4], 1.0f0))
    space == 0 && return map(Float64, scene.projectionview)
    space == 1 && return (2 / width, 0.0, 0.0, 0.0, 0.0, 2 / height, 0.0, 0.0, 0.0, 0.0, -1.0e-4, 0.0, -1.0, -1.0, 0.0, 1.0)
    space == 2 && return (2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, -1.0, 0.0, 1.0)
    space == 3 && return NO_CHANGE
    return map(Float64, scene.projection)
end
const NO_CHANGE = ntuple(i -> i % 5 == 1 ? 1.0 : 0.0, 16)
# Whether the camera shows what is farther away smaller.
has_perspective(matrix) = (matrix[4], matrix[8], matrix[12]) != (0, 0, 0)

# Send the shared values of a scene or a plot to its buffer, which is made before the first time.
function send!(core::At{Core}, uniform::UInt32, numbers::List{Float32}, is_new::Bool, bytes::Int = 4 * length(numbers))
    is_new && buffer!(core.commands, uniform, bytes, UNIFORM)
    write!(core.commands, uniform, 0, numbers)
    return nothing
end

const Matrix4 = NTuple{16, Float64}
@noinline append_matrix!(numbers::List{Float32}, matrix::Matrix4) = add!(numbers, map(Float32, matrix))

# A scene can lie partly outside of the picture, but Safari refuses to draw into a rectangle that does. So the camera shows
# only the part of the scene that is `seen` in the picture. `whole` is where the entire scene would be.
function cut(matrix::Matrix4, whole::Rectangle, seen::Rectangle)
    whole == seen && return matrix
    (x, y, w, h), (cx, cy, cw, ch) = whole, seen
    scale = (w / cw, h / ch)
    shift = ((2x + w - 2cx) / cw - 1, 1 - (2y + h - 2cy) / ch)
    return ntuple(Val(16)) do i
        @inline
        row, column = (i - 1) & 3 + 1, (i - 1) >> 2
        row > 2 ? matrix[i] : scale[row] * matrix[i] + shift[row] * matrix[4column + 4]
    end
end

# The product of two matrices.
@noinline times(a::Matrix4, b::Matrix4) = ntuple(Val(16)) do i
    @inline
    row, column = (i - 1) & 3 + 1, 4 * ((i - 1) >> 2)
    a[row] * b[column + 1] + a[row + 4] * b[column + 2] + a[row + 8] * b[column + 3] + a[row + 12] * b[column + 4]
end
# The inverse of a matrix, from the determinants of its 2 x 2 parts.
@noinline function inverse(m::Matrix4)
    a(i, j) = m[4i + j + 1]
    s0, s1, s2 = a(0, 0) * a(1, 1) - a(1, 0) * a(0, 1), a(0, 0) * a(1, 2) - a(1, 0) * a(0, 2), a(0, 0) * a(1, 3) - a(1, 0) * a(0, 3)
    s3, s4, s5 = a(0, 1) * a(1, 2) - a(1, 1) * a(0, 2), a(0, 1) * a(1, 3) - a(1, 1) * a(0, 3), a(0, 2) * a(1, 3) - a(1, 2) * a(0, 3)
    c5, c4, c3 = a(2, 2) * a(3, 3) - a(3, 2) * a(2, 3), a(2, 1) * a(3, 3) - a(3, 1) * a(2, 3), a(2, 1) * a(3, 2) - a(3, 1) * a(2, 2)
    c2, c1, c0 = a(2, 0) * a(3, 3) - a(3, 0) * a(2, 3), a(2, 0) * a(3, 2) - a(3, 0) * a(2, 2), a(2, 0) * a(3, 1) - a(3, 0) * a(2, 1)
    d = 1 / (s0 * c5 - s1 * c4 + s2 * c3 + s3 * c2 - s4 * c1 + s5 * c0)
    return (
        (a(1, 1) * c5 - a(1, 2) * c4 + a(1, 3) * c3) * d, (-a(0, 1) * c5 + a(0, 2) * c4 - a(0, 3) * c3) * d,
        (a(3, 1) * s5 - a(3, 2) * s4 + a(3, 3) * s3) * d, (-a(2, 1) * s5 + a(2, 2) * s4 - a(2, 3) * s3) * d,
        (-a(1, 0) * c5 + a(1, 2) * c2 - a(1, 3) * c1) * d, (a(0, 0) * c5 - a(0, 2) * c2 + a(0, 3) * c1) * d,
        (-a(3, 0) * s5 + a(3, 2) * s2 - a(3, 3) * s1) * d, (a(2, 0) * s5 - a(2, 2) * s2 + a(2, 3) * s1) * d,
        (a(1, 0) * c4 - a(1, 1) * c2 + a(1, 3) * c0) * d, (-a(0, 0) * c4 + a(0, 1) * c2 - a(0, 3) * c0) * d,
        (a(3, 0) * s4 - a(3, 1) * s2 + a(3, 3) * s0) * d, (-a(2, 0) * s4 + a(2, 1) * s2 - a(2, 3) * s0) * d,
        (-a(1, 0) * c3 + a(1, 1) * c1 - a(1, 2) * c0) * d, (a(0, 0) * c3 - a(0, 1) * c1 + a(0, 2) * c0) * d,
        (-a(3, 0) * s3 + a(3, 1) * s1 - a(3, 2) * s0) * d, (a(2, 0) * s3 - a(2, 1) * s1 + a(2, 2) * s0) * d,
    )
end

# ## Plots

# Whether attribute `i` of the plot is an array. `i` is 0 if the kind lacks the attribute.
@noinline has_array(plot::At{Plot}, i::Int) = i != 0 && plot.arrays[i] != 0
@noinline array_of(core::At{Core}, plot::At{Plot}, i::Int) = core.figure.arrays[plot.arrays[i]]
@noinline value_of(plot::At{Plot}, kind::At{<:Kind}, i::Int) = i == 0 ? 0.0f0 : plot.values[4 * place(kind, i) + 1]

# How many points or triangles the plot has.
function count_pieces(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    kind.pieces == EACH_FACE && return has_array(plot, kind.roles.faces) ? length(array_of(core, plot, kind.roles.faces)) : 0
    kind.pieces == EACH_STRING && return plot.strings
    kind.pieces == ONE_BOX && return 1
    points = has_array(plot, kind.roles.position) ? length(array_of(core, plot, kind.roles.position)) : 1
    kind.pieces in (EACH_POINT, EACH_PLACE) && return points
    return value_of(plot, kind, kind.roles.segments) > 0 ? points ÷ 2 : max(points - 1, 0)
end

# `way` is how the plot is drawn: see `Way`.
features_of(core::At{Core}, plot::At{Plot}) = features_of(core, plot, plot.way, is_soft(core, plot))
function features_of(core::At{Core}, plot::At{Plot}, way::Way, soft::Bool = false)
    kind = KINDS[plot.kind]
    roles = kind.roles
    ## Whether each piece is drawn under those before it.
    goes_under = way == NEWEST_FIRST || way == FARTHEST_FIRST && goes_nearest_first(core, plot)
    features = has_painter(plot) ? PAINTED : Features(0)
    has_array(plot, roles.clip_planes) && (features |= CUT)
    is_picture = false
    if has_array(plot, roles.color)
        color = array_of(core, plot, roles.color)
        is_picture = color.dims == 2
        is_picture && (features |= PICTURE)
        color.source.width == 1 && has_array(plot, roles.colormap) && (features |= VALUES)
    end
    has_array(plot, roles.pattern) && (features |= DASHES)
    (has_array(plot, roles.presence) || value_of(plot, kind, roles.presence) < 1) && (features |= PRESENCE)
    if kind.pieces == EACH_POINT
        has_array(plot, roles.outlines) && value_of(plot, kind, roles.shape) == 3 && (features |= CURVES)
        value_of(plot, kind, roles.strokewidth) != 0 && (features |= RIM)
        value_of(plot, kind, roles.glowwidth) > 0 && (features |= RIM)
    end
    kind.pieces == EACH_STRING && return CURVES | features & PAINTED
    if value_of(plot, kind, roles.written) > 0
        features = features & ~(PRESENCE | RIM) | WRITTEN
    end
    if kind.pieces in (EACH_POINT, EACH_SEGMENT) && features & WRITTEN == 0 && !is_picture
        if plot.opaque && !soft && !goes_under && features & (PAINTED | PRESENCE) == 0 && !plot.overdraw && !plot.transparency
            if features & (RIM | DASHES) == 0 && has_plain_shape(plot, kind)
                features = features & ~CURVES | SOLID
            else
                features |= HARD
                features & (RIM | CURVES | DASHES) == 0 && core.samples == 1 && is_round(core, plot) && (features |= ROUND)
                ## The distance to the outline tells where the edges are.
                features & CURVES != 0 && (features |= RIM)
            end
            core.smooths && plot.saves_edges && plot.shows_edges && (features |= EDGES)
        end
    end
    ## Through a sphere that is cut or mixes its colors without an order, its far side shows.
    plot.are_small_balls && (plot.opaque || way == FARTHEST_FIRST) && !plot.overdraw && !plot.transparency && features & (CUT | PICTURE | PRESENCE | PAINTED) == 0 && (features |= BALL | DEPTH | HARD)
    plot.see_through && (features |= SEE_THROUGH)
    if kind.pieces in (EACH_FACE, EACH_PLACE) && core.smooths && !plot.fxaa
        plot.opaque && !plot.overdraw && !plot.transparency && features & (PRESENCE | PAINTED) == 0 && (features |= SHARP)
    end
    sums(plot) && (features |= SEE_THROUGH | TRANSPARENCY)
    if value_of(plot, kind, roles.shading) > 0 && (kind.pieces == ONE_BOX || has_array(plot, roles.normal))
        features |= LIT
    end
    ## A shader for circles alone is shorter and faster, but it draws nothing else.
    plot.shares && count_pieces(core, plot) < MANY_LAYERS && (features &= ~ROUND)
    way == IN_PARTS && (features |= LISTED)
    way == FARTHEST_FIRST && (features |= ORDERED)
    (way == WITH_FEWER_POINTS || way == NEWEST_FIRST && plot.has_fewer_points) && (features |= THINNED)
    goes_under && (features |= kind.pieces in (EACH_POINT, EACH_SEGMENT) && features & (CURVES | PICTURE | WRITTEN | PAINTED) == 0 ? UNDER | COUNTS : UNDER)
    core.newest_first && kind.pieces == EACH_FACE && (features |= UNDER)
    features & (LIT | CUT) != 0 && (features |= WORLD)
    features & UNDER == 0 && (features |= sampled(core))
    kind.pieces == ONE_BOX && (features |= DEPTH | (roles.algorithm == 0 ? Features(0) : look(value_of(plot, kind, roles.algorithm))))
    reads_texture(core, plot) && (features |= FROM_TEXTURE)
    return features
end

# Whether the graphics card can draw the pieces of a plot as plain triangles. A browser allows 8 arrays for the corners of a plot, and one of
# them can be the list of the pieces to draw.
function has_plain_shape(plot::At{Plot}, kind::At{<:Kind})
    kind.pieces == EACH_SEGMENT && return true
    value_of(plot, kind, kind.roles.shape) in (1, FAST_PIXEL) || has_array(plot, kind.roles.triangles) || return false
    arrays = 1
    for i in 1:length(kind.attributes)
        arrays += has_array(plot, i) && is_read(kind.attributes[i], SOLID) && stages_of(kind.attributes[i], SOLID) & UInt8(VERTEX) != 0
    end
    return arrays <= 8
end

# Whether each piece of a plot is a mesh, whose triangles are in the array `faces`.
has_triangles(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}) = kind.pieces == EACH_PLACE && features_of(core, plot) & BALL == 0

# How many corners the graphics card draws for each piece of a plot.
function corners_of(core::At{Core}, plot::At{Plot}, kind::At{<:Kind})
    roles = kind.roles
    kind.pieces == ONE_BOX && return 14
    has_triangles(core, plot, kind) && return 3 * length(array_of(core, plot, roles.faces))
    if kind.pieces == EACH_SEGMENT
        (features_of(core, plot) & SOLID == 0 || value_of(plot, kind, roles.segments) > 0 && value_of(plot, kind, roles.cap) != 2) && return 4
        ## The strip has the two corners at the sides of the segment twice.
        return round_corners(core.px * value_of(plot, kind, roles.share_of_width) * value_of(plot, kind, roles.largest) / 2) + 2
    end
    is_filled = kind.pieces == EACH_POINT && features_of(core, plot) & SOLID != 0 && value_of(plot, kind, roles.shape) == 3
    return is_filled ? length(array_of(core, plot, roles.triangles)) : 4
end
# The fewest corners with which a circle of this radius in pixels looks round. The sides of a polygon with n corners lie up to (π / n)² / 2 of the
# radius inside of the circle, which has to be less than `ROUGHNESS` pixels. The ends of a line need two corners that lie opposite to each other,
# above and below the center, and with corners in pairs only the polygons with 6, 10, 14, … have them.
function round_corners(radius::Float32)
    fewest = 3.1415927f0 * Base.Math.sqrt_llvm(radius / (2 * ROUGHNESS))
    return fewest < MOST_CORNERS ? max(6, 4 * cld(unsafe_trunc(Int, fewest) - 1, 4) + 2) : MOST_CORNERS
end
const ROUGHNESS, MOST_CORNERS = 0.25f0, 62

# ## The values of a volume
#
# A volume mixes the values around each step of a ray, and a graphics card can do that by itself if they are in a texture. So the core copies the values
# there. If the card lacks this ability, or if a transition computes the values anew for each frame, the shader reads the eight values from the buffer.

# Whether the graphics card mixes the values of this plot.
function reads_texture(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    core.mixes_values && kind.pieces == ONE_BOX && kind.roles.algorithm != 0 && value_of(plot, kind, kind.roles.interpolate) != 0 && has_array(plot, kind.roles.color) || return false
    array = array_of(core, plot, kind.roles.color)
    return array.source == Source(DECIMAL, 1) && !array.is_between && maximum(counts_of(plot, kind)) <= LONGEST_VOLUME
end
const LONGEST_VOLUME = 2048   # Every graphics card allows a texture with sides of this length.
counts_of(plot::At{Plot}, kind::At{<:Kind}) = (first = 4 * place(kind, kind.roles.counts); ntuple(i -> whole(plot.values[first + i]), Val(3)))

# Copy the values of a volume to its texture, if they are new.
@noinline function fill_texture!(core::At{Core}, plot::At{Plot})
    reads_texture(core, plot) || return nothing
    kind, list = KINDS[plot.kind], core.commands
    array, counts = array_of(core, plot, kind.roles.color), counts_of(plot, kind)
    array.is_copied && array.counts == counts && return nothing
    if array.counts != counts
        array.texture == 0 && (array.texture = new_id!(core))
        volume_texture!(list, array.texture, counts)
        array.counts = counts
        ## The plots that use the array need a group with the new texture.
        array.made += 1
    end
    known = find(core.pipelines, FILLING_KEY)
    if known == 0
        known = Int(new_id!(core))
        put!(core.pipelines, FILLING_KEY, known)
        text!(empty!(core.shader), FILLING, Features(0))
        compute_pipeline!(list, known % UInt32, core.shader, (Binding(READS_BUFFER, COMPUTING), Binding(WRITES_VOLUME, COMPUTING)))
    end
    group = new_id!(core)
    group!(list, group, known % UInt32, array.buffer, Level(array.texture, 0))
    compute!(list)
    dispatch!(list, known % UInt32, group, map(count -> cld(count, 4), counts)...)
    drop_group!(list, group)
    array.is_copied = true
    return nothing
end
const FILLING_KEY = mixed(typemax(UInt64), UInt64(1) << 63)

# Whether `shapes.wgsl` can draw the circles of a plot from their centers and radii in pixels. They have to face the user, and an ellipse has to lie
# along the edges of the screen.
function is_round(core::At{Core}, plot::At{Plot})
    kind = KINDS[plot.kind]
    roles = kind.roles
    value_of(plot, kind, roles.shape) == 0 && space_of(plot, roles.markerspace) == PIXELS && value_of(plot, kind, roles.transform_marker) == 0 && !has_array(plot, roles.rotation) || return false
    size, scale, rotation = 4 * place(kind, roles.size), 4 * place(kind, roles.scale), 4 * place(kind, roles.rotation)
    plot.values[rotation + 1] == 0 && plot.values[rotation + 2] == 0 || return false
    return plot.values[rotation + 3] == 0 || !has_array(plot, roles.size) && plot.values[size + 1] == plot.values[size + 2] && plot.values[scale + 1] == plot.values[scale + 2]
end

# The way to look at a volume, by the number of Makie's `RaymarchAlgorithm`. A higher number is that of `contour!`.
function look(algorithm::Float32)
    algorithm == 0 && return SURFACE
    algorithm == 2 && return HIGHEST
    algorithm == 4 && return SUMS
    algorithm == 5 && return SMOKE | INDEXED
    return algorithm > 5 ? SHELLS : SMOKE
end

# Bring the plot on the graphics card up to date: its shared values, its pipeline, and the group of its buffers.
function update!(core::At{Core}, plot::At{Plot})
    has_painter(plot) && send_painter!(core, plot)
    has_part(core, VOLUME_PART) && fill_texture!(core, plot)
    made = given = 0
    for number in plot.arrays
        number == 0 && continue
        made += core.figure.arrays[number].made
        given += core.figure.arrays[number].given
    end
    plot.way == FARTHEST_FIRST && (made += Int(core.orderings[plot.ordering].list) << 32)
    ## An animation can have moved the pieces.
    plot.changed |= made != plot.drawn_with || given != plot.given
    plot.given = given
    count_pieces(core, plot) == 0 && return nothing
    kind = KINDS[plot.kind]
    kind.pieces == EACH_SEGMENT && set_value!(plot, kind.roles.corners, 1, Float32(corners_of(core, plot, kind)))
    kind.roles.hard_edges > 0 && set_value!(plot, kind.roles.hard_edges, 1, Float32(is_fast_pixel(plot) || !plot.saves_edges && !(plot.msaa && features_of(core, plot) & UNDER != 0)))
    plot.changed || return nothing
    plot.shares = false
    features = features_of(core, plot)
    pipeline = UInt32(0)
    if can_share(core, plot, kind, features)
        plot.shares = true
        features = features_of(core, plot)
        pipeline = pipeline_for_several!(core, plot, kind, features)
    end
    if has_array(plot, kind.roles.position)
        plot.values[4 * place(kind, kind.roles.position) + 1] = Float32(array_of(core, plot, kind.roles.position).source.width)
    end
    if features & PICTURE != 0
        color = array_of(core, plot, kind.roles.color)
        first = 4 * place(kind, kind.roles.color)
        plot.values[first + 1], plot.values[first + 2] = Float32(color.size[1]), Float32(color.size[2])
    end
    if plot.shares
        needs = needs_of(plot, kind, features)
        set_value!(plot, kind.roles.has, 1, Float32(needs & 0xffffff))
        set_value!(plot, kind.roles.has, 2, Float32(needs >> FIRST_ARRAY_BIT))
    end
    send!(core, plot.uniform, plot.values, plot.pipeline == 0)
    is_as_pixels(plot) && (features = pixel_features(core, plot) | DEPTH)
    pipeline == 0 && (pipeline = pipeline_for!(core, plot, kind, is_as_pixels(plot) ? PIXELS_SHADER : kind.shader, features))
    is_new = features & DASHES != 0 && make_room!(core, plot)
    has_selection(plot) && (is_new |= make_lists!(core, plot, plot.selection))
    is_new |= pipeline != plot.pipeline || made != plot.drawn_with
    if is_new
        plot.pipeline, plot.drawn_with = pipeline, made
        group!(core, plot, kind, plot.group, pipeline, features)
        measures = TESTS | MEASURES | features & CUT
        plot.way == FARTHEST_FIRST && group!(core.commands, plot.selection.test, pipeline_for!(core, plot, kind, kind.shader, measures), resources!(core, plot, kind, measures))
    end
    if has_selection(plot)
        update_selection!(core, plot, kind, features)
    elseif plot.selection.count > 0
        drop_selection!(core.commands, plot.selection)
    end
    return nothing
end

# Give a shader that draws the plot what it reads.
function group!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, id::UInt32, pipeline::UInt32, features::Features)
    resources = resources!(core, plot, kind, features)
    if features & FROM_TEXTURE != 0
        group!(core.commands, id, pipeline, resources, Level(array_of(core, plot, kind.roles.color).texture, 0), Mixer())
    else
        group!(core.commands, id, pipeline, resources)
    end
    return nothing
end

# The buffers of the plot in the order of the lines `@binding` in its shader. `which` is the list that says which pieces to draw.
function resources!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features, which::Int = 1)
    list = empty!(core.resources)
    push!(list, core.figure.scenes[plot.scene].uniform)
    push!(list, plot.uniform)
    if plot.shares && (features ⊻ features_of(core, plot)) & ~SEE_THROUGH == 0
        ## The shader reads an array that the plot lacks for other plots only, so any array can take its place.
        for i in 1:length(kind.attributes)
            is_shared_array(kind, kind.attributes[i], features) && push!(list, array_of(core, plot, has_array(plot, i) ? i : kind.roles.position).buffer)
        end
        push!(list, plot.way == ALL_PIECES ? array_of(core, plot, kind.roles.position).buffer : buffer_of(core, plot, LIST_BUFFER, which))
        return list
    end
    for i in 1:length(kind.attributes)
        is_read(kind.attributes[i], features) && has_array(plot, i) && push!(list, array_of(core, plot, i).buffer)
    end
    for added in added_buffers(features)
        added.access == NO_ACCESS || push!(list, buffer_of(core, plot, added.name, which))
    end
    features & PAINTED != 0 && features & COMPUTES == 0 && push!(list, plot.paint)
    return list
end
function buffer_of(core::At{Core}, plot::At{Plot}, name::BufferName, which::Int)
    name == LENGTHS_BUFFER && return plot.lengths.buffer
    name == LIST_BUFFER && plot.way == FARTHEST_FIRST && return core.orderings[plot.ordering].list
    name == DISTANCES_BUFFER && return core.orderings[plot.ordering].distances
    name == LIST_BUFFER && return which == 1 || plot.selection.is_sorted ? plot.selection.lists[1] : plot.selection.lists[2]
    name == FARTHEST_BUFFER && return core.farthest
    name == BITS_BUFFER && return plot.selection.bits
    name == LIMITS_BUFFER && return LIMITS_FOUND
    ## The buffer `blocks` of a line has the pixels of markers.
    return is_as_pixels(plot) ? core.figure.plots[plot.holder].selection.blocks : plot.selection.blocks
end

# The fewest pieces of an opaque plot whose colors replace those behind them, so that the graphics card can skip its hidden layers. The other plots share their shader with
# transparent ones, which a webpage then compiles once for both. With an M1 Pro, 9,000 segments of a wide line across each other take 3 ms if they replace
# each other and 16 ms if not.
const MANY_LAYERS = 1000

# ### One shader for several plots
#
# Compiling a shader takes 0.1 s in Safari, and one that draws several kinds of plots takes little longer. So if a figure needs a new shader, it gets one for
# all of its plots that can share it. If that is not the first one of its class, or not the first figure of the webpage, the shader can draw every plot of the class. A plot that comes later takes a shader that is there already, if that has all it needs, and so does another figure of the
# same webpage: the host looks for one.
#
# Plots share a shader if they have the same *class*: their kind, and the way in which the graphics card joins their colors with those behind them.

# The features that plots with one shader can differ in. Circles alone and plain shapes have no picture, no outline and no stroke,
# and plain shapes need no code for edges of any kind.
function shares_of(kind::At{<:Kind}, features::Features)
    features & (ROUND | SOLID) == 0 && return kind.shares
    return kind.shares & ~(PICTURE | CURVES | RIM | (features & SOLID != 0 ? HARD : Features(0)))
end
# What a plot needs of a shader: the bits of its features that not all plots of its kind have, and of its arrays.
function needs_of(plot::At{Plot}, kind::At{<:Kind}, features::Features)
    needs, bit = features & shares_of(kind, features), FIRST_ARRAY_BIT
    for i in 1:length(kind.attributes)
        is_shared_array(kind, kind.attributes[i], features) || continue
        has_array(plot, i) && (needs |= UInt64(1) << bit)
        bit += 1
    end
    return needs
end
# All bits that `needs_of` can give.
function all_needs(kind::At{<:Kind}, features::Features)
    needs, bit = shares_of(kind, features), FIRST_ARRAY_BIT
    for attribute in kind.attributes
        is_shared_array(kind, attribute, features) || continue
        needs |= UInt64(1) << bit
        bit += 1
    end
    return needs
end
class_of(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features, covers::Bool) = mixed(mixed(plot.kind % UInt64, features & ~(shares_of(kind, features) | PRESENCE)), UInt64(covers) | UInt64(blend_of(core, plot, features, covers)) << 1)

# Whether the plot can share a shader. A line with dashes can't, because it reads a buffer that others lack. Neither can a marker made of several triangles, because a browser
# allows only 8 arrays. A long line has a shader of its own, because each corner would ask which parts apply: with an M1 Pro, a line of a million
# points would take 30 to 70 % longer.
function can_share(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features)
    kind.shares != 0 && !core.newest_first && plot.way in (ALL_PIECES, IN_PARTS) && features & (PAINTED | DASHES | BALL | CUT & ~kind.shares) == 0 && has_array(plot, kind.roles.position) || return false
    features & SOLID != 0 && has_array(plot, kind.roles.triangles) && return false
    kind.pieces == EACH_SEGMENT && count_pieces(core, plot) >= MANY_LAYERS && return false
    for i in 1:length(kind.attributes)
        attribute = kind.attributes[i]
        is_shared_array(kind, attribute, features) && has_array(plot, i) && i != kind.roles.position || continue
        array_of(core, plot, i).source == shared_source(attribute, features & VALUES != 0) || return false
    end
    return array_of(core, plot, kind.roles.position).source.element == DECIMAL
end

# A pipeline for this plot and all others of the figure that can share it.
function pipeline_for_several!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features)
    has_many = covers_others(core, plot, features)
    class, all = class_of(core, plot, kind, features, has_many), all_needs(kind, features)
    with = needs_of(plot, kind, features)
    ## Code for plots that lack a feature is long only for these two. So each shared shader has the code for plots that lack any of the others.
    without = all & ~(with & (HARD | CURVES))
    for shared in core.shared
        covers(shared.coverage, Coverage(class, with, all & ~with)) && return shared.pipeline
    end
    for other in core.figure.plots
        other.exists && other.kind == plot.kind && count_pieces(core, other) > 0 || continue
        its_features = features_of(core, other)
        can_share(core, other, kind, its_features) || continue
        covers_its = covers_others(core, other, its_features)
        covers_its || (its_features &= ~ROUND)
        ## Whether the plots change the depths is no part of the shader, so both kinds get one with the same text, which compiles once.
        class_of(core, other, kind, its_features & ~SEE_THROUGH, covers_its) == class_of(core, plot, kind, features & ~SEE_THROUGH, has_many) || continue
        needs = needs_of(other, kind, its_features)
        with |= needs
        without |= all & ~needs & (HARD | CURVES)
    end
    ## The host may have a shader that covers no more than this.
    needed = Coverage(class, with, without)
    is_first = core.is_first
    for shared in core.shared
        is_first &= shared.coverage.class != class
    end
    is_first || (with = without = all)
    id = new_id!(core)
    push!(core.shared, SharedPipeline(needed, id))
    bindings = empty!(core.bindings)
    push!(bindings, Binding(READS_UNIFORM, VERTEX | FRAGMENT), Binding(READS_UNIFORM, VERTEX | FRAGMENT))
    for attribute in kind.attributes
        is_shared_array(kind, attribute, features) && push!(bindings, Binding(READS_BUFFER, stages_of(attribute, features)))
    end
    push!(bindings, Binding(READS_BUFFER, VERTEX))
    shared_text!(empty!(core.shader), kind, with | features & ~shares_of(kind, features), without | ~features & ~all, has_many)
    drawing_pipeline!(core, plot, kind, id, features, has_many, Coverage(class, with, without), needed)
    return id
end

# The pipeline for a plot with these features and arrays. The first plot that needs it makes it.
function pipeline_for!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, body::Constants{UInt8}, features::Features)
    computes = features & COMPUTES != 0
    ## A computation needs only the places of the pieces, and not their colors.
    computes && (features &= ~PAINTED)
    covers = covers_others(core, plot, features)
    key = describe_shader!(core, plot, kind, features, covers)
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    shader_text!(empty!(core.shader), kind, body, core.sources, features, covers, plot.painter.text)
    computes ? compute_pipeline!(core.commands, id, core.shader, core.bindings) : drawing_pipeline!(core, plot, kind, id, features, covers)
    return id
end

# A graphics card draws every hidden layer of a plot whose colors join those behind them. If they replace those, it can skip them.
covers_others(core::At{Core}, plot::At{Plot}, features::Features) = !core.newest_first && features & COMPUTES == 0 && (features & EDGES != 0 || count_pieces(core, plot) >= MANY_LAYERS && hides(core, plot))

# Whether each pixel counts the layers of a line that is drawn from the newest segment on. A plot with fewer pieces than a pixel needs can fill none, and so it doesn't count.
counts_layers(core::At{Core}, plot::At{Plot}, features::Features) = KINDS[plot.kind].pieces != EACH_FACE && !(core.newest_first && core.smooths && plot.fxaa && !plot.saves_edges) && features & (UNDER | ORDERED) == UNDER &&
    most_layers(core, plot) <= (core.newest_first ? min(127, count_pieces(core, plot)) : 127)

# Put the types of the arrays that the shader reads into `sources`, and its buffers into `bindings`. Returns a number that is another one for each shader.
function describe_shader!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, features::Features, covers::Bool)
    computes = features & COMPUTES != 0
    key = mixed(mixed(plot.kind % UInt64, UInt64(features & ~PRESENCE)), UInt64(covers) | UInt64(counts_layers(core, plot, features)) << 1 | UInt64(core.newest_first ? 1 + (plot.fxaa && core.smooths) + 2can_hide(core, plot) : 0) << 2)
    features & PAINTED != 0 && (key = mixed(key, plot.painter.key))
    sources = empty!(core.sources)
    bindings = empty!(core.bindings)
    push!(bindings, Binding(READS_UNIFORM, computes ? COMPUTING : VERTEX | FRAGMENT))
    push!(bindings, Binding(READS_UNIFORM, computes ? COMPUTING : VERTEX | FRAGMENT))
    for i in 1:length(kind.attributes)
        source = has_array(plot, i) && is_read(kind.attributes[i], features) ? array_of(core, plot, i).source : ONE_VALUE
        i == kind.roles.position && is_many(source) && (source = Source(source.element, 3))
        push!(sources, source)
        key = mixed(key, (source.width % UInt64) << 4 | UInt64(UInt8(source.element)))
        is_many(source) && push!(bindings, Binding(READS_BUFFER, stages_of(kind.attributes[i], features)))
    end
    for added in added_buffers(features)
        added.access == NO_ACCESS || push!(bindings, Binding(added.access, added.stages))
    end
    features & PAINTED != 0 && push!(bindings, Binding(READS_UNIFORM, FRAGMENT))
    if features & FROM_TEXTURE != 0
        push!(bindings, Binding(READS_VOLUME, FRAGMENT))
        push!(bindings, Binding(MIXES_VALUES, FRAGMENT))
    end
    return key
end

# Make the pipeline that draws with `core.shader` and `core.bindings`.
function drawing_pipeline!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, id::UInt32, features::Features, covers::Bool, coverage::Coverage = ONE_PLOT, needed::Coverage = coverage)
    bindings, has_runs = core.bindings, features & ORDERED != 0
    depth = Depth(DEPTH32, AS_NEAR, features & SEE_THROUGH == 0)
    topology = kind.pieces in (EACH_FACE, EACH_PLACE) && features & BALL == 0 || features & SOLID != 0 && has_array(plot, kind.roles.triangles) ? TRIANGLES : STRIP
    if features & TRANSPARENCY != 0
        pipeline!(core.commands, id, core.shader, bindings; targets = (Target(RGBA16, ADD), Target(R8, LET_THROUGH)), topology, samples = core.samples, depth, coverage, needed)
    elseif features & NUMBERS != 0
        pipeline!(core.commands, id, core.shader, bindings; targets = (Target(RG32U, REPLACE),), topology, depth, has_runs, coverage, needed)
    elseif core.newest_first
        is_smoothed = core.smooths && plot.fxaa && kind.pieces != EACH_STRING
        test = plot.way == NEWEST_FIRST && counts_layers(core, plot, features) ? (features & COUNTS != 0 ? FRONTS_DOWN : COUNTS_DOWN) : plot.way != NEWEST_FIRST && can_hide(core, plot) ? FILLS : is_smoothed && (plot.way != NEWEST_FIRST || !plot.saves_edges) ? MARKS : NOT_FULL
        pipeline!(core.commands, id, core.shader, bindings; targets = (Target(SCREEN_FORMAT, test == FILLS && is_smoothed ? UNDERLIE_COLORS : UNDERLIE),), topology, depth = Depth(STENCIL8, test, false), coverage, needed)
    elseif features & UNDER != 0
        fronts = features & COUNTS != 0
        depth = features & ORDERED != 0 ? Depth(DEPTH24_STENCIL8, fronts ? FRONTS_NEAR : COUNTS_NEAR, false) : counts_layers(core, plot, features) ? Depth(STENCIL8, fronts ? FRONTS_DOWN : COUNTS_DOWN, false) : NO_DEPTH
        pipeline!(core.commands, id, core.shader, bindings; targets = (Target(features & ORDERED != 0 ? RGBA16 : RGBA8, UNDERLIE),), topology, depth, has_runs)
    else
        pipeline!(core.commands, id, core.shader, bindings; targets = (Target(SCREEN_FORMAT, blend_of(core, plot, features, covers)),), topology, samples = core.samples, depth, has_runs, coverage, needed)
    end
    return nothing
end
# ## Dashes

const BLOCK = 1024   # as in `lengths.wgsl`

# Give the plot a buffer for the lengths along its line, and return whether that is a new one.
function make_room!(core::At{Core}, plot::At{Plot})
    points = length(array_of(core, plot, KINDS[plot.kind].roles.position))
    points == plot.lengths.count && return false
    buffer!(core.commands, plot.lengths.buffer, 4 * (points + cld(points, BLOCK)), STORAGE)
    plot.lengths.count = points
    return true
end

"""
Tell the core that the host has compiled another shader. The host leaves out what it has no shader for yet, so the next
frame computes the lengths of all dashed lines and the points of all large lines again. It also forgets which pieces of
the large plots were visible in the last frame: if only some of the shaders that find them were ready, the list of those
pieces is wrong.
"""
function shader_ready!(core::At{Core})
    ## JavaScript can ask for the shaders of several saved figures before it shows one.
    foreach(compute_again!, core.states)
    compute_again!(core.figure)
    return nothing
end
function compute_again!(figure::At{Figure})
    for scene in figure.scenes
        scene.changed = true
    end
    for array in figure.arrays
        array.is_copied = false
    end
    for plot in figure.plots
        plot.changed |= plot.way != ALL_PIECES
        plot.selection.is_outdated = true
    end
    return nothing
end

# A dashed line that moved on the screen gets new lengths.
@noinline function measure_dashes!(core::At{Core})
    figure, started = core.figure, false
    for i in figure.order, k in figure.scenes[i].plots
        scene, plot = figure.scenes[i], figure.plots[k]
        kind = KINDS[plot.kind]
        (scene.changed || plot.changed) && is_drawn(core, scene, plot) && has_array(plot, kind.roles.pattern) || continue
        value_of(plot, kind, kind.roles.segments) > 0 && continue
        points, groups = plot.lengths.count, plot.lengths.groups
        started || compute!(core.commands)
        started = true
        for (own, feature, times) in ((groups[1], FIRST, cld(points, 64BLOCK)), (groups[2], SECOND, 1), (groups[3], THIRD, cld(points, 256)))
            feature == FIRST || points > BLOCK || break
            pipeline = pipeline_for!(core, plot, kind, LENGTHS, feature)
            group!(core.commands, own, pipeline, resources!(core, plot, kind, feature))
            dispatch!(core.commands, pipeline, own, times)
        end
    end
    return nothing
end

# ## The frame

is_drawn(core::At{Core}, scene::At{Scene}, plot::At{Plot}) = plot.visible && is_shown(core, scene) && count_pieces(core, plot) > 0

# Whether all plots of the figure lie flat, so that the order of drawing alone says what is in front.
function is_in_plane(core::At{Core}, figure::At{Figure})
    asks = false
    for i in figure.order, k in figure.scenes[i].plots
        scene, plot = figure.scenes[i], figure.plots[k]
        is_drawn(core, scene, plot) || continue
        asks |= plot.ftbc
        flat_depth(scene, plot) >= 0 && !plot.msaa && !sums(plot) && !plot.overdraw && !is_fast_pixel(plot) || return false
    end
    return asks
end

# Draw the frame from its newest piece on, and the background last. Each piece goes under those that are there already, and a pixel that is full takes no more of them:
#
#     newest plot ──▶ … ──▶ oldest plot ──▶ background
#
# The alpha of the frame says how much of a pixel is covered, and its counter how many pieces it still takes. The counters start at the number that the faintest plot needs.
@noinline function draw_newest_first!(core::At{Core})
    figure, list = core.figure, core.commands
    clear = (1.0f0, 1.0f0, 1.0f0, 1.0f0)
    for i in figure.order
        scene = figure.scenes[i]
        scene.parent == 0 && scene.clear && (clear = scene.color; break)
    end
    most = 1
    for i in figure.order, k in figure.scenes[i].plots
        plot = figure.plots[k]
        is_drawn(core, figure.scenes[i], plot) && counts_layers(core, plot, features_of(core, plot)) && (layers = most_layers(core, plot)) <= 127 && (most = max(most, layers))
    end
    render!(list, Attachment(frame_colors(core), true, (0.0f0, 0.0f0, 0.0f0, 0.0f0)); depth = PICTURE_DEPTHS, far = most)
    for n in length(figure.groups):-1:1
        draw!(core, figure.groups[n])
    end
    viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
    ## The shader draws a triangle with one color, which the background's number gives it.
    color = round_to_byte(clear[1]) | round_to_byte(clear[2]) << 8 | round_to_byte(clear[3]) << 16
    if core.smooths
        draw!(list, background_pipeline!(core, NOT_FULL), NO_GROUP, 3, 1, color)
        draw!(list, background_pipeline!(core, MARKED), NO_GROUP, 3)
    else
        draw!(list, background_pipeline!(core, ALWAYS), NO_GROUP, 3, 1, color)
    end
    return nothing
end
round_to_byte(x::Float32) = unsafe_trunc(UInt32, 255 * min(max(x, 0.0f0), 1.0f0) + 0.5f0)
# Draws the background under all that is there. If `smooth.wgsl` follows, the alpha still says how much of a pixel was mixed while it was drawn, and what is marked counts as not mixed.
function background_pipeline!(core::At{Core}, test::DepthTest)
    key = UInt64(1) << 63 | UInt64(1) << 62 | UInt64(UInt32(test))
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), AGAIN, FIRST)
    pipeline!(core.commands, id, core.shader, (); targets = (Target(SCREEN_FORMAT, test == NOT_FULL ? UNDERLIE_COLORS : test == MARKED ? UNDERLIE_ALONE : UNDERLIE),), topology = TRIANGLES, depth = Depth(STENCIL8, test, false))
    group!(core.commands, NO_GROUP, id)
    return id
end

function draw_groups!(core::At{Core})
    figure, list = core.figure, core.commands
    clear = (1.0f0, 1.0f0, 1.0f0, 1.0f0)
    for i in figure.order
        scene = figure.scenes[i]
        scene.parent == 0 && scene.clear && (clear = scene.color; break)
    end
    clear = (clear[1], clear[2], clear[3], 1.0f0)
    core.rounds > 0 && draw_round!(core, 1)
    ## Whether the last `render!` still goes on, with colors and depths.
    drawn, goes_on = 0, false
    for group in figure.groups
        has_plots(core, group) || continue
        drawn += 1
        ## Plots that are drawn from their nearest piece on go on a texture of their own, which needs the depths of the others: see `order.jl`.
        ordering = find_order(core, group)
        goes_over = ordering > 0 && core.orderings[ordering].layers > 0
        is_split = goes_over && has_others(core, group)
        in_parts = is_in_parts(core, group)
        goes_over && !is_split && draw_nearest_first!(core, core.orderings[ordering], false)
        in_parts && drop_covered!(core, group)
        if goes_on && !goes_over && !in_parts
            viewport!(list, 0, 0, core.size..., (0, 0, core.size...))
            draw!(list, again_pipeline!(core), NO_GROUP, 3)
        else
            render!(list, Attachment(frame_colors(core), drawn == 1, clear); depth = PICTURE_DEPTHS, far = 1.0f0, shown = shows_at_end(core))
        end
        if in_parts
            draw!(core, group, HIDING_PASS)
            test_pieces!(core, group)
            go_on!(core)
            draw!(core, group, MISSING_PASS)
            draw!(core, group, MIXING_PASS)
        elseif has_layers(core, group) || is_in_space(core, group)
            draw!(core, group, HIDING_PASS)
            draw!(core, group, MIXING_PASS)
        else
            draw!(core, group)
        end
        draw_see_through!(core, group, ordering, is_split)
        mixes = has_plots(core, group, true)
        mixes && draw_transparent!(core, group)
        goes_on = !is_split && !mixes
    end
    drawn == 0 && render!(list, Attachment(frame_colors(core), true, clear); depth = PICTURE_DEPTHS, far = 1.0f0, shown = shows_at_end(core))
    return nothing
end
# Whether `draw_groups!` draws the whole frame with one `render!`. The others are for figures where something has to read the frame before the rest is drawn: for the test of
# large plots, for meshes and the like with `transparency = true`, and for see-through plots that are drawn from the nearest piece on.
function fits_one_pass(core::At{Core})
    core.rounds > 1 && return false
    drawn = 0
    for group in core.figure.groups
        has_plots(core, group) || continue
        drawn += 1
        (is_in_parts(core, group) || has_plots(core, group, true)) && return false
        ordering = find_order(core, group)
        ordering > 0 && core.orderings[ordering].layers > 0 && (drawn > 1 || has_others(core, group)) && return false
    end
    return true
end
# Whether the frame goes to the screen as soon as it is drawn, as the mean of the colors of each pixel.
shows_at_end(core::At{Core}) = core.samples > 1 && core.is_in_one_pass
# Draw on the frame again, after something else was drawn.
go_on!(core::At{Core}) = render!(core.commands, Attachment(frame_colors(core), false, (0.0f0, 0.0f0, 0.0f0, 0.0f0)); depth = PICTURE_DEPTHS)
# Whether a plot of a scene in the group belongs to it.
is_in(group::Group, scene::At{Scene}, plot::At{Plot}) = group.raised == (scene.parent == 0 && plot.height > RAISED)
# `transparency` asks only for plots that `draw_transparent!` draws.
function has_plots(core::At{Core}, group::Group, transparency::Bool = false)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            is_in(group, scene, plot) && is_drawn(core, scene, plot) && (sums(plot) || !transparency) && return true
        end
    end
    return false
end

# Whether the depth alone decides what is in front of the plots that hide something, so that they can come before those with soft edges. A soft edge keeps
# its depth, and what is drawn later behind it would be missing there.
function is_in_space(core::At{Core}, group::Group)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            is_in(group, scene, plot) && is_drawn(core, scene, plot) && hides(core, plot) && looks_along_axis(scene, plot) && return false
        end
    end
    return true
end
# Whether the plots of the group have layers: see `large.jl`.
function has_layers(core::At{Core}, group::Group)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            is_in(group, scene, plot) && is_drawn(core, scene, plot) && return plot.has_layers
        end
    end
    return false
end

# Whether a plot of the group is drawn in parts.
function is_in_parts(core::At{Core}, group::Group)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            plot = figure.plots[k]
            plot.way == IN_PARTS && is_in(group, scene, plot) && is_drawn(core, scene, plot) && return true
        end
    end
    return false
end

# Which plots to draw, and how. The last three are those of a group in parts: the plots that hide something, their missing pieces, and the
# plots that mix with what is behind them. Those of `SEE_THROUGH_PASS` come after all others (`order.jl`),
# and at last those of `TRANSPARENCY_PASS`.
@enum Pass OPAQUE_PASS SEE_THROUGH_PASS TRANSPARENCY_PASS NUMBERS_PASS HIDING_PASS MISSING_PASS MIXING_PASS
function is_in(pass::Pass, core::At{Core}, plot::At{Plot})
    pass == NUMBERS_PASS && return true
    pass == SEE_THROUGH_PASS && return plot.see_through
    pass == TRANSPARENCY_PASS && return sums(plot)
    (plot.see_through || sums(plot)) && return false
    pass == OPAQUE_PASS && return true
    pass == MISSING_PASS && return plot.way == IN_PARTS
    return hides(core, plot) == (pass == HIDING_PASS)
end

# In a 2D axis, a plot with soft edges has to come after all that lies behind it, also in other scenes: the frame of an axis after the contents. So flat plots
# are drawn from the back to the front.
function draw!(core::At{Core}, group::Group, pass::Pass = OPAQUE_PASS, area::Rectangle = (0, 0, core.size[1], core.size[2]))
    figure, ranked = core.figure, empty!(core.ranked)
    ## With layers, the last plot comes first, so that the graphics card skips what it hides.
    backwards = core.newest_first && pass == OPAQUE_PASS || pass == HIDING_PASS && has_layers(core, group)
    are_flat = backwards || pass in (OPAQUE_PASS, MIXING_PASS)
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene && is_shown(core, scene) && !is_empty(overlap(on_screen(core, place(core, scene.shown)), area)) || continue
        scene.drawn_round = 0
        for k in scene.plots
            plot = figure.plots[k]
            is_in(group, scene, plot) && is_in(pass, core, plot) && is_drawn(core, scene, plot) || continue
            depth = are_flat ? flat_depth(scene, plot) : 0.0
            are_flat &= depth >= 0
            n = length(ranked) + 1
            push!(ranked, Ranked(backwards ? depth : -depth, backwards ? -n : n, k))
        end
    end
    are_flat && sort_list!(ranked, core.spare_ranked)
    before = pieces = 0
    for one in ranked
        plot = figure.plots[one.number]
        plot.scene == before || viewport!(core, figure.scenes[plot.scene], area)
        before = plot.scene
        ## The card collects all triangles of a pass before it draws them, and is faster with fewer.
        if core.newest_first && pass == OPAQUE_PASS
            pieces += count_pieces(core, plot)
            if pieces > MOST_AT_ONCE && pieces > count_pieces(core, plot)
                go_on!(core)
                viewport!(core, figure.scenes[plot.scene], area)
                pieces = count_pieces(core, plot)
            end
        end
        draw!(core, plot, area, pass)
    end
    return nothing
end
# Draw only where the scene shows, in `area`.
function viewport!(core::At{Core}, scene::At{Scene}, area::Rectangle = (0, 0, core.size[1], core.size[2]))
    x, y, width, height = on_screen(core, place(core, scene.area))
    return viewport!(core.commands, x, y, width, height, overlap(on_screen(core, place(core, scene.shown)), area))
end
function draw!(core::At{Core}, plot::At{Plot}, area::Rectangle, pass::Pass)
    kind = KINDS[plot.kind]
    pieces = count_pieces(core, plot)
    if is_as_pixels(plot)
        return draw_pixels!(core, plot, kind, pass == NUMBERS_PASS ? NUMBERS : Features(0))
    elseif core.newest_first && plot.way == NEWEST_FIRST && pass != NUMBERS_PASS
        count = pieces
        draw!(core.commands, plot.pipeline, plot.group, 4, features_of(core, plot) & COUNTS != 0 ? count + count ÷ counted_after(plot) : count)
        return nothing
    elseif plot.way == NEWEST_FIRST && pass != NUMBERS_PASS
        ## The plots of a round are on one texture.
        scene = core.figure.scenes[plot.scene]
        plot.round == scene.drawn_round && return nothing
        scene.drawn_round = plot.round
        if plot.round != core.round
            draw_round!(core, plot.round)
            go_on!(core)
            viewport!(core, scene, area)
        end
        draw!(core.commands, newest_pipeline!(core), NEWEST_GROUP, 3, 1, layer_of(plot))
        return nothing
    elseif plot.way != ALL_PIECES && pass != NUMBERS_PASS
        return draw_selected!(core, plot, kind, pass)
    end
    pipeline, own_group = plot.pipeline, plot.group
    if pass == NUMBERS_PASS
        features = features_of(core, plot) & ~(HARD | ROUND | SEE_THROUGH | TRANSPARENCY | LISTED | THINNED | UNDER | ORDERED | COUNTS | PAINTED | DASHES | SHARP | EDGES | SAMPLES) | NUMBERS
        ## A marker is a rectangle here, but a line keeps its shape.
        kind.pieces == EACH_SEGMENT || (features &= ~SOLID)
        pipeline = pipeline_for!(core, plot, kind, kind.shader, features)
        own_group = plot.numbers_group
        group!(core, plot, kind, own_group, pipeline, features)
    end
    if kind.pieces == EACH_FACE && core.newest_first && pass != NUMBERS_PASS
        ## The shader reads the faces, from the last one on.
        draw!(core.commands, pipeline, own_group, 3pieces)
    elseif kind.pieces == EACH_FACE
        draw_indexed!(core.commands, pipeline, own_group, array_of(core, plot, kind.roles.faces).buffer, 3pieces)
    elseif has_triangles(core, plot, kind)
        faces = array_of(core, plot, kind.roles.faces)
        draw_indexed!(core.commands, pipeline, own_group, faces.buffer, 3 * length(faces), pieces)
    else
        draw!(core.commands, pipeline, own_group, pass == NUMBERS_PASS && kind.pieces == EACH_POINT ? 4 : corners_of(core, plot, kind), pieces)
    end
    return nothing
end
# Draw the markers that `pixels.wgsl` wrote into the pixels, and those that are too large for it. `NUMBERS` as `what` draws their numbers.
@noinline function draw_pixels!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, what::Features)
    list, selection = core.commands, plot.selection
    draw!(list, pipeline_for!(core, plot, kind, PIXELS_SHADER, pixel_features(core, plot) | DEPTH | what), plot.group, 4, prod(pixel_tiles(core, core.figure.scenes[plot.scene])))
    plot.way == SMALL_AS_PIXELS && draw_indirect!(list, pipeline_for!(core, plot, kind, kind.shader, features_of(core, plot) | LISTED | what), selection.rest, selection.draws, 0)
    return nothing
end

# Draw the pieces of a large plot that are in one of its two lists: those that were visible in the last frame, or those that are missing.
@noinline function draw_selected!(core::At{Core}, plot::At{Plot}, kind::At{<:Kind}, pass::Pass)
    selection = plot.selection
    is_first = plot.way == WITH_FEWER_POINTS || pass == HIDING_PASS
    pipeline, group = plot.pipeline, plot.group
    offset = is_first ? 0 : 20
    is_first || (group = selection.rest)
    if has_triangles(core, plot, kind)
        draw_indexed_indirect!(core.commands, pipeline, group, array_of(core, plot, kind.roles.faces).buffer, selection.draws, offset)
    else
        draw_indirect!(core.commands, pipeline, group, selection.draws, offset)
    end
    return nothing
end

# ### Plots with `transparency = true`
#
# Such a plot hides nothing, also where its colors are opaque. The pieces of lines, markers and texts are sorted, as those of other plots that something shows through: see
# `order.jl`. But two large triangles can cross each other, and then neither is in front. So the colors of meshes, surfaces, volumes and polygons are mixed without an order, and
# each piece shows. The colors are only about right, because nothing tells which piece is in front. The pieces go into two textures, after all other plots of the group:
#
#     SUM_COLORS   the sum of the colors, in which a near or solid piece counts more
#     SUM_HIDES    how much of the background still shows: (1 - opacity 1) * (1 - opacity 2) * …
#
# `together.wgsl` then divides the sum by its weights, and lays this mean color over the picture. This is the method of McGuire
# and Bavoil, "Weighted Blended Order-Independent Transparency" (2013).
# Whether `draw_transparent!` draws the plot.
sums(plot::At{Plot}) = plot.transparency && !(KINDS[plot.kind].pieces in (EACH_POINT, EACH_SEGMENT))
@noinline function draw_transparent!(core::At{Core}, group::Group)
    list = core.commands
    pipeline = together_pipeline!(core)
    if core.sum_size != core.size
        core.sum_size = core.size
        texture!(list, SUM_COLORS, core.size..., RGBA16; samples = core.samples, usage = ATTACHMENT | TEXTURE_BINDING | ONE_FRAME)
        texture!(list, SUM_HIDES, core.size..., R8; samples = core.samples, usage = ATTACHMENT | TEXTURE_BINDING | ONE_FRAME)
        group!(list, TOGETHER_GROUP, pipeline, Level(SUM_COLORS, 0), Level(SUM_HIDES, 0))
    end
    render!(list, Attachment(SUM_COLORS, true, (0.0f0, 0.0f0, 0.0f0, 0.0f0)), Attachment(SUM_HIDES, true, (1.0f0, 1.0f0, 1.0f0, 1.0f0)); depth = PICTURE_DEPTHS)
    draw!(core, group, TRANSPARENCY_PASS)
    render!(list, Attachment(frame_colors(core), false, (0.0f0, 0.0f0, 0.0f0, 0.0f0)))
    draw!(list, pipeline, TOGETHER_GROUP, 3)
    return nothing
end

# If the frame has edges to smooth, or four colors in each pixel, it goes on a texture first, which `smooth.wgsl` puts on the screen. Otherwise it goes straight
# on the screen.
frame_colors(core::At{Core}) = core.smooths || core.samples > 1 ? PICTURE_COLORS : UInt32(SCREEN)
function choose_smoothing!(core::At{Core}, figure::At{Figure})
    smooths, samples = false, 1
    for plot in figure.plots
        plot.exists && plot.visible || continue
        ## Text and other plots that something shows through have soft edges already.
        ## Drawn from the newest piece on, lines and markers mix their edges in every case.
        core.newest_first && plot.saves_edges && KINDS[plot.kind].pieces in (EACH_POINT, EACH_SEGMENT, EACH_STRING) && continue
        smooths |= plot.fxaa || plot.saves_edges && plot.opaque && KINDS[plot.kind].pieces in (EACH_POINT, EACH_SEGMENT)
        plot.msaa && (samples = 4)
    end
    ## Four colors in each pixel are smooth edges already.
    smooths &= samples == 1
    (smooths, samples) == (core.smooths, core.samples) && return nothing
    core.smooths, core.samples = smooths, samples
    foreach(plot -> (plot.changed = true), figure.plots)
    ## The next frame needs other textures.
    core.frame_size = (0, 0)
    return nothing
end
# Make the textures of the frame, if those of the last frame don't fit this one.
function make_frame!(core::At{Core})
    list, samples, is_in_one_pass = core.commands, core.samples, fits_one_pass(core)
    if (core.size, is_in_one_pass) != (core.frame_size, core.is_in_one_pass) || core.newest_first != core.was_newest_first
        core.frame_size, core.is_in_one_pass, core.was_newest_first = core.size, is_in_one_pass, core.newest_first
        is_read = ATTACHMENT | TEXTURE_BINDING | ONE_FRAME
        texture!(list, PICTURE_DEPTHS, core.size..., core.newest_first ? STENCIL8 : DEPTH32; samples, usage = core.newest_first ? UInt32(ATTACHMENT) : is_in_one_pass ? UInt32(ATTACHMENT | ONE_PASS) : UInt32(is_read))
        if frame_colors(core) == PICTURE_COLORS
            texture!(list, PICTURE_COLORS, core.size..., SCREEN_FORMAT; samples, usage = shows_at_end(core) ? ATTACHMENT | ONE_PASS : is_read)
        else
            drop_texture!(list, PICTURE_COLORS)
        end
        core.smooths ? group!(list, SMOOTH_GROUP, smooth_pipeline!(core), Level(PICTURE_COLORS, 0)) : drop_group!(list, SMOOTH_GROUP)
        ## These read the depths, or lie beside them.
        core.sum_size, core.has_deep_group, core.has_deep_over_group, core.has_farthest_group = (0, 0), false, false, false
        is_in_one_pass && foreach(id -> drop_texture!(list, id), (SUM_COLORS, SUM_HIDES))
    end
    core.farthest_size == core.size && group_farthest!(core)
    return nothing
end
# The feature of all shaders that draw on the frame or read it.
sampled(core::At{Core}) = core.samples > 1 ? SAMPLES : Features(0)
# How the colors of a plot join those behind them, and what that does to the alpha of the frame: see `smooth.wgsl`.
function blend_of(core::At{Core}, plot::At{Plot}, features::Features, covers::Bool)
    features & (EDGES | SHARP) != 0 && return REPLACE
    stays_as_it_is(core, plot, features) && return LEAVE_ALONE
    covers && return REPLACE
    return can_hide(core, plot) ? COVER : COVER_COLORS
end
# Whether `smooth.wgsl` leaves out the plot, because it has soft edges already, or shows a picture or markers `FastPixel()`, which have to stay sharp.
function stays_as_it_is(core::At{Core}, plot::At{Plot}, features::Features)
    is_fast_pixel(plot) && return true
    has_edges = KINDS[plot.kind].pieces in (EACH_POINT, EACH_SEGMENT, EACH_STRING)
    ## The grid of a 3D axis crosses the edges of the plots in it, which stay smooth.
    return has_edges && plot.saves_edges && !plot.transparency && features & (HARD | SOLID | ROUND) == 0 || core.smooths && !plot.fxaa
end
function smooth_pipeline!(core::At{Core})
    key = UInt64(1) << 63 | UInt64(core.newest_first) << 61
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), SMOOTH, core.newest_first ? FIRST : Features(0))
    pipeline!(core.commands, id, core.shader, (Binding(READS_TEXTURE, FRAGMENT),); targets = (Target(SCREEN_FORMAT, REPLACE),), topology = TRIANGLES)
    return id
end
# Draws a triangle that makes the frame far away again.
function again_pipeline!(core::At{Core})
    key = UInt64(1) << 63 | FIRST | sampled(core)
    known = find(core.pipelines, key)
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, key, Int(id))
    text!(empty!(core.shader), AGAIN, Features(0))
    pipeline!(core.commands, id, core.shader, (); targets = (Target(SCREEN_FORMAT, COVER_COLORS),), topology = TRIANGLES, samples = core.samples, depth = Depth(DEPTH32, ALWAYS, true))
    group!(core.commands, NO_GROUP, id)
    return id
end

function together_pipeline!(core::At{Core})
    known = find(core.pipelines, UInt64(TRANSPARENCY | sampled(core)))
    known == 0 || return known % UInt32
    id = new_id!(core)
    put!(core.pipelines, UInt64(TRANSPARENCY | sampled(core)), Int(id))
    text!(empty!(core.shader), TOGETHER, sampled(core))
    reads = Binding(core.samples > 1 ? READS_SAMPLES : READS_TEXTURE, FRAGMENT)
    pipeline!(core.commands, id, core.shader, (reads, reads);
        targets = (Target(SCREEN_FORMAT, COVER_COLORS),), topology = TRIANGLES, samples = core.samples)
    return id
end

# ## What is at a place
#
# To find what the user points at, the core draws the figure once more, into a texture that holds two numbers for each
# pixel: that of the plot, and that of the piece of the plot, such as a marker. The host then reads the pixels
# around the pointer:
#
#     0,0   0,0   0,0   0,0
#     0,0   7,41  7,41  0,0        marker 41 of plot 7, counted from 0
#     0,0   7,41  7,41  9,2        segment 2 of plot 9, a line
#     0,0   0,0   9,2   9,2

"""
Write the commands that draw the numbers of the pieces into the texture `PIECE_NUMBERS`, and return them. The other
arguments are those of [`draw!`](@ref). Only the pixels in `area` count: its left and top edge, its width and its height.
"""
function draw_numbers!(core::At{Core}, width::Int, height::Int, px::Float32, area::Rectangle, state::Int = 1, corner::NTuple{2, Float32} = upper_left(core.states[state], height, px))
    figure = core.states[state]
    prepare!(core, figure, width, height, px, corner)
    list = core.commands
    if core.numbers_size != (width, height)
        core.numbers_size = (width, height)
        texture!(list, PIECE_NUMBERS, width, height, RG32U; usage = ATTACHMENT | COPIED)
        texture!(list, PIECE_DEPTHS, width, height, DEPTH32)
    end
    nothing_there = (0.0f0, 0.0f0, 0.0f0, 0.0f0)
    render!(list, Attachment(PIECE_NUMBERS, true, nothing_there); depth = PIECE_DEPTHS, far = 1.0f0)
    for group in figure.groups
        has_plots(core, group) || continue
        render!(list, Attachment(PIECE_NUMBERS, false, nothing_there); depth = PIECE_DEPTHS, far = 1.0f0)
        draw!(core, group, NUMBERS_PASS, area)
    end
    finish!(list)
    core.finished = true
    return list
end

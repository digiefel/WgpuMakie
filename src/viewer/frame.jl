# # Drawing a picture
#
# `draw!` writes the commands for one picture of the figure. Its scenes come in *groups*: a block of the figure, such as an
# axis, with all scenes inside it. Each group starts with new depths, so that a block covers the ones before it. Within
# a group, the scenes come in the order of the tree, and the plots of a scene from the lowest to the highest:
#
#     clear ──▶ group 1: new depths, its plots ──▶ group 2: new depths, its plots ──▶ … ──▶ screen
#
# What changed since the last picture goes to the graphics card first. After a zoom that is the camera of one scene.

"""
Write the commands that draw the figure on the screen, `width` x `height` pixels with `px` pixels for each unit of the
figure, and return them. `state` says which figure, if the core holds several. The next call of `read!` or `draw!` starts a new list.
"""
draw!(core::Core, width::Int, height::Int, px::Float32, state::Int = 1) = draw_figure!(core, core.states[state], width, height, px)
function draw_figure!(core::Core, figure::Figure, width::Int, height::Int, px::Float32)
    prepare!(core, figure, width, height, px)
    draw_groups!(core)
    finish!(core.commands)
    core.finished = true
    return core.commands
end

# Send what changed since the last picture to the graphics card.
function prepare!(core::Core, figure::Figure, width::Int, height::Int, px::Float32)
    list = open_list!(core)
    core.figure = figure
    if core.size != (width, height) || core.px != px
        core.size, core.px = (width, height), px
        texture!(list, PICTURE_COLORS, width, height, SCREEN_FORMAT; samples = 4)
        texture!(list, PICTURE_DEPTHS, width, height, DEPTH32; samples = 4)
        for state in core.states, scene in state.scenes
            scene.changed = true
        end
    end
    figure.sorted || sort_parts!(figure)
    for i in figure.order
        update!(core, figure.scenes[i])
    end
    for i in figure.order
        scene = figure.scenes[i]
        for k in scene.plots
            update!(core, figure.plots[k])
        end
    end
    measure_dashes!(core)
    for i in figure.order
        figure.scenes[i].changed = false
        for k in figure.scenes[i].plots
            figure.plots[k].changed = false
        end
    end
    return nothing
end

# ## The order

# A block arranges its own scenes within 100 of its height: the background of an axis is at -100. So a scene that lies higher
# above its parent starts a group of its own, which is drawn after all blocks, such as an open menu. A plot of the figure
# itself that lies higher than that comes last of all, such as a tooltip.
const RAISED = 100

function sort_parts!(figure::Figure)
    for scene in figure.scenes
        empty!(scene.plots)
    end
    for (i, plot) in enumerate(figure.plots)
        plot.exists && push!(figure.scenes[plot.scene].plots, i)
    end
    ## `translate!` lifts a plot, and then the order in which the plots were added decides, as in the other backends.
    height(i) = figure.plots[i].height
    for scene in figure.scenes
        sort!(scene.plots; lt = (a, b) -> (height(a), figure.plots[a].order) < (height(b), figure.plots[b].order))
    end
    for i in figure.order
        scene = figure.scenes[i]
        scene.group = group_of(figure, i)
        scene.changed = true
    end
    empty!(figure.groups)
    for i in figure.order
        figure.scenes[i].group == i && push!(figure.groups, Group(i, false))
        figure.scenes[i].parent == 0 && push!(figure.groups, Group(i, true))
    end
    height_of(group) = (z = figure.scenes[group.scene].z; group.raised ? Inf32 : z > RAISED ? z : 0.0f0)
    sort!(figure.groups; lt = (a, b) -> height_of(a) < height_of(b))
    figure.sorted = true
    return nothing
end

# The scene that starts the group of scene `i`.
function group_of(figure::Figure, i::Int)
    while true
        scene = figure.scenes[i]
        scene.parent == 0 && return i
        parent = figure.scenes[scene.parent]
        (parent.parent == 0 || scene.z - parent.z > RAISED) && return i
        i = scene.parent
    end
end

# ## Scenes

# A rectangle of the picture in whole pixels: its left and top edges, its width and its height.
const Rectangle = NTuple{4, Int}
whole(x::Float32) = unsafe_trunc(Int, round(x))
function place(core::Core, area::NTuple{4, Float32})
    x, y, width, height = area .* core.px
    h = max(whole(height), 1)
    return (whole(x), whole(core.size[2] - (y + h)), max(whole(width), 1), h)
end
on_screen(core::Core, r::Rectangle) = overlap(r, (0, 0, core.size[1], core.size[2]))
function overlap(a::Rectangle, b::Rectangle)
    x, y = max(a[1], b[1]), max(a[2], b[2])
    return (x, y, min(a[1] + a[3], b[1] + b[3]) - x, min(a[2] + a[4], b[2] + b[4]) - y)
end
is_empty(r::Rectangle) = r[3] <= 0 || r[4] <= 0
# Whether anything of the scene is in the picture.
is_shown(core::Core, scene::Scene) = scene.visible && scene.shown[3] > 0 && scene.shown[4] > 0 && !is_empty(on_screen(core, place(core, scene.shown)))

function update!(core::Core, scene::Scene)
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
    push!(numbers, Float32(seen[3]))
    push!(numbers, Float32(seen[4]))
    push!(numbers, core.px)
    push!(numbers, 0.0f0)
    send!(core, scene.uniform, numbers, !scene.made)
    scene.made = true
    return nothing
end

# The camera of a space, with the numbers of `space` in `kinds.jl`: from its units to the picture.
function camera(scene::Scene, space::Int)
    width, height = Float64(max(scene.area[3], 1.0f0)), Float64(max(scene.area[4], 1.0f0))
    space == 0 && return map(Float64, scene.projectionview)
    space == 1 && return (2 / width, 0.0, 0.0, 0.0, 0.0, 2 / height, 0.0, 0.0, 0.0, 0.0, -1.0e-4, 0.0, -1.0, -1.0, 0.0, 1.0)
    space == 2 && return (2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, -1.0, -1.0, 0.0, 1.0)
    space == 3 && return NO_CHANGE
    return map(Float64, scene.projection)
end
const NO_CHANGE = ntuple(i -> i % 5 == 1 ? 1.0 : 0.0, 16)

# Send the shared values of a scene or a plot to its buffer, which is made before the first time.
function send!(core::Core, uniform::UInt32, numbers::Vector{Float32}, is_new::Bool)
    is_new && buffer!(core.commands, uniform, 4 * length(numbers), UNIFORM)
    write!(core.commands, uniform, 0, numbers)
    return nothing
end

const Matrix4 = NTuple{16, Float64}
function append_matrix!(numbers::Vector{Float32}, matrix::Matrix4)
    for value in matrix
        push!(numbers, Float32(value))
    end
    return nothing
end

# A scene can lie partly outside of the picture, but Safari refuses to draw into a rectangle that does. So the camera shows
# only the part of the scene that is `seen` in the picture. `whole` is where the entire scene would be.
function cut(matrix::Matrix4, whole::Rectangle, seen::Rectangle)
    whole == seen && return matrix
    (x, y, w, h), (cx, cy, cw, ch) = whole, seen
    scale = (w / cw, h / ch)
    shift = ((2x + w - 2cx) / cw - 1, 1 - (2y + h - 2cy) / ch)
    return ntuple(Val(16)) do i
        row, column = (i - 1) & 3 + 1, (i - 1) >> 2
        row > 2 ? matrix[i] : scale[row] * matrix[i] + shift[row] * matrix[4column + 4]
    end
end

# The inverse of a matrix, from the determinants of its 2 x 2 parts.
function inverse(m::Matrix4)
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
has_array(plot::Plot, i::Int) = i != 0 && plot.arrays[i] != 0
array_of(core::Core, plot::Plot, i::Int) = core.figure.arrays[plot.arrays[i]]
value_of(plot::Plot, kind::Kind, i::Int) = i == 0 ? 0.0f0 : plot.values[4 * kind.places[i] + 1]

# How many points or triangles the plot has.
function count_pieces(core::Core, plot::Plot)
    kind = KINDS[plot.kind]
    kind.pieces == EACH_FACE && return has_array(plot, kind.roles.faces) ? length(array_of(core, plot, kind.roles.faces)) : 0
    kind.pieces == EACH_STRING && return plot.strings
    points = has_array(plot, kind.roles.position) ? length(array_of(core, plot, kind.roles.position)) : 1
    kind.pieces == EACH_POINT && return points
    return value_of(plot, kind, kind.roles.segments) > 0 ? points ÷ 2 : max(points - 1, 0)
end

function features_of(core::Core, plot::Plot)
    kind = KINDS[plot.kind]
    roles = kind.roles
    features = 0x00000000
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
    kind.pieces == EACH_STRING && return CURVES
    if value_of(plot, kind, roles.written) > 0
        features = features & ~(PRESENCE | RIM) | WRITTEN
    end
    kind.pieces != EACH_FACE && plot.opaque && !plot.overdraw && !is_picture && (features |= HARD)
    return features
end

# Bring the plot on the graphics card up to date: its shared values, its pipeline, and the group of its buffers.
function update!(core::Core, plot::Plot)
    made = 0
    for number in plot.arrays
        number == 0 || (made += core.figure.arrays[number].made)
    end
    plot.changed || made != plot.drawn_with || return nothing
    count_pieces(core, plot) == 0 && return nothing
    kind = KINDS[plot.kind]
    features = features_of(core, plot)
    if features & PICTURE != 0
        color = array_of(core, plot, kind.roles.color)
        first = 4 * kind.places[kind.roles.color]
        plot.values[first + 1], plot.values[first + 2] = Float32(color.size[1]), Float32(color.size[2])
    end
    send!(core, plot.uniform, plot.values, plot.pipeline == 0)
    pipeline = pipeline_for!(core, plot, kind, kind.shader, features)
    count = features & DASHES != 0 ? make_room!(core, plot) : false
    if pipeline != plot.pipeline || made != plot.drawn_with || count
        plot.pipeline, plot.drawn_with = pipeline, made
        group!(core.commands, plot.group, pipeline, resources!(core, plot, kind, features))
    end
    return nothing
end

# The buffers of the plot in the order of the lines `@binding` in its shader, after the two uniforms.
function resources!(core::Core, plot::Plot, kind::Kind, features::UInt32)
    list = empty!(core.resources)
    push!(list, core.figure.scenes[plot.scene].uniform)
    push!(list, plot.uniform)
    for i in 1:length(kind.attributes)
        kind.attributes[i].stages != 0 && has_array(plot, i) && push!(list, array_of(core, plot, i).buffer)
    end
    features & NEEDS_LENGTHS != 0 && push!(list, plot.lengths.buffer)
    return list
end
const NEEDS_LENGTHS = DASHES | FIRST | SECOND | THIRD
const COMPUTES = FIRST | SECOND | THIRD

# The pipeline for a plot with these features and arrays. The first plot that needs it makes it.
function pipeline_for!(core::Core, plot::Plot, kind::Kind, body::Vector{ShaderPart}, features::UInt32)
    computes = features & COMPUTES != 0
    key = mixed(mixed(UInt64(plot.kind), UInt64(features)), UInt64(plot.overdraw))
    sources = empty!(core.sources)
    bindings = empty!(core.bindings)
    push!(bindings, Binding(READS_UNIFORM, computes ? COMPUTING : VERTEX | FRAGMENT))
    push!(bindings, Binding(READS_UNIFORM, computes ? COMPUTING : VERTEX | FRAGMENT))
    for i in 1:length(kind.attributes)
        source = has_array(plot, i) ? array_of(core, plot, i).source : ONE_VALUE
        push!(sources, source)
        key = mixed(key, UInt64(source.width) << 4 | UInt64(UInt8(source.element)))
        stages = kind.attributes[i].stages
        is_many(source) && stages != 0 && push!(bindings, Binding(READS_BUFFER, computes ? COMPUTING : stages))
    end
    features & NEEDS_LENGTHS != 0 && push!(bindings, Binding(computes ? WRITES_BUFFER : READS_BUFFER, computes ? COMPUTING : FRAGMENT))
    known = get(core.pipelines, key, UInt32(0))
    known == 0 || return known
    id = core.pipelines[key] = new_id!(core)
    shader_text!(empty!(core.shader), kind, body, sources, features)
    if computes
        compute_pipeline!(core.commands, id, core.shader, bindings)
    else
        depth = plot.overdraw ? Depth(DEPTH32, ALWAYS, false) : Depth(DEPTH32, AS_NEAR, true)
        topology = kind.pieces == EACH_FACE ? TRIANGLES : STRIP
        numbers = features & NUMBERS != 0
        pipeline!(core.commands, id, core.shader, bindings; targets = (numbers ? Target(RG32U, REPLACE) : Target(SCREEN_FORMAT, COVER),),
            topology, samples = numbers ? 1 : 4, depth)
    end
    return id
end
# One number from two, which other pairs of numbers practically never give.
mixed(a::UInt64, b::UInt64) = (h = (a ⊻ b) * 0x9e3779b97f4a7c15; h ⊻ h >> 29)

# ## Dashes

const BLOCK = 256   # as in `lengths.wgsl`

# Give the plot a buffer for the lengths along its line, and return whether that is a new one.
function make_room!(core::Core, plot::Plot)
    points = length(array_of(core, plot, KINDS[plot.kind].roles.position))
    points == plot.lengths.count && return false
    buffer!(core.commands, plot.lengths.buffer, 4 * (points + cld(points, BLOCK)), STORAGE)
    plot.lengths.count = points
    return true
end

"""
Tell the core that the host has compiled another shader. The host leaves out what it has no shader for yet, so the next
picture computes the lengths of all dashed lines again.
"""
function shader_ready!(core::Core)
    for scene in core.figure.scenes
        scene.changed = true
    end
    return nothing
end

# A dashed line that moved on the screen gets new lengths.
function measure_dashes!(core::Core)
    figure, started = core.figure, false
    for i in figure.order, k in figure.scenes[i].plots
        scene, plot = figure.scenes[i], figure.plots[k]
        kind = KINDS[plot.kind]
        (scene.changed || plot.changed) && is_drawn(core, scene, plot) && has_array(plot, kind.roles.pattern) || continue
        value_of(plot, kind, kind.roles.segments) > 0 && continue
        points = plot.lengths.count
        started || compute!(core.commands)
        started = true
        for (step, feature, times) in ((1, FIRST, cld(points, 64BLOCK)), (2, SECOND, 1), (3, THIRD, cld(points, BLOCK)))
            pipeline = pipeline_for!(core, plot, kind, LENGTHS, feature)
            group!(core.commands, plot.lengths.groups[step], pipeline, resources!(core, plot, kind, feature))
            dispatch!(core.commands, pipeline, plot.lengths.groups[step], times)
        end
    end
    return nothing
end

# ## The picture

is_drawn(core::Core, scene::Scene, plot::Plot) = plot.visible && is_shown(core, scene) && count_pieces(core, plot) > 0

function draw_groups!(core::Core)
    figure, list = core.figure, core.commands
    clear = (1.0f0, 1.0f0, 1.0f0, 1.0f0)
    for i in figure.order
        scene = figure.scenes[i]
        scene.parent == 0 && scene.clear && (clear = scene.color; break)
    end
    groups = 0
    for group in figure.groups
        groups += has_plots(core, group)
    end
    groups == 0 && return render!(list, Attachment(PICTURE_COLORS, SCREEN, true, clear); depth = PICTURE_DEPTHS, far = 1.0f0)
    drawn = 0
    for group in figure.groups
        has_plots(core, group) || continue
        drawn += 1
        render!(list, Attachment(PICTURE_COLORS, drawn == groups ? UInt32(SCREEN) : NOTHING, drawn == 1, clear); depth = PICTURE_DEPTHS, far = 1.0f0)
        draw!(core, group)
    end
    return nothing
end
# Whether a plot of a scene in the group belongs to it.
is_in(group::Group, scene::Scene, plot::Plot) = group.raised == (scene.parent == 0 && plot.height > RAISED)
function has_plots(core::Core, group::Group)
    figure = core.figure
    for i in figure.order
        scene = figure.scenes[i]
        scene.group == group.scene || continue
        for k in scene.plots
            is_in(group, scene, figure.plots[k]) && is_drawn(core, scene, figure.plots[k]) && return true
        end
    end
    return false
end

function draw!(core::Core, group::Group, area::Rectangle = (0, 0, core.size[1], core.size[2]), numbers::Bool = false)
    for i in core.figure.order
        scene = core.figure.scenes[i]
        scene.group == group.scene && is_shown(core, scene) && draw!(core, group, scene, area, numbers)
    end
    return nothing
end
function draw!(core::Core, group::Group, scene::Scene, area::Rectangle, numbers::Bool)
    x, y, width, height = on_screen(core, place(core, scene.area))
    shown = overlap(on_screen(core, place(core, scene.shown)), area)
    is_empty(shown) && return nothing
    viewport!(core.commands, x, y, width, height, shown)
    for k in scene.plots
        plot = core.figure.plots[k]
        is_in(group, scene, plot) && is_drawn(core, scene, plot) || continue
        kind = KINDS[plot.kind]
        pieces = count_pieces(core, plot)
        pipeline = numbers ? pipeline_for!(core, plot, kind, kind.shader, features_of(core, plot) & ~HARD | NUMBERS) : plot.pipeline
        if kind.pieces == EACH_FACE
            draw_indexed!(core.commands, pipeline, plot.group, array_of(core, plot, kind.roles.faces).buffer, 3pieces)
        elseif kind.pieces == EACH_STRING
            ## As many corners as `melting.wgsl` counts.
            draw!(core.commands, pipeline, plot.group, 22, pieces)
        else
            draw!(core.commands, pipeline, plot.group, 4, pieces)
        end
    end
    return nothing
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
function draw_numbers!(core::Core, width::Int, height::Int, px::Float32, area::Rectangle, state::Int = 1)
    figure = core.states[state]
    prepare!(core, figure, width, height, px)
    list = core.commands
    if core.numbers_size != (width, height)
        core.numbers_size = (width, height)
        texture!(list, PIECE_NUMBERS, width, height, RG32U; usage = ATTACHMENT | COPIED)
        texture!(list, PIECE_DEPTHS, width, height, DEPTH32)
    end
    nothing_there = (0.0f0, 0.0f0, 0.0f0, 0.0f0)
    render!(list, Attachment(PIECE_NUMBERS, NOTHING, true, nothing_there); depth = PIECE_DEPTHS, far = 1.0f0)
    for group in figure.groups
        has_plots(core, group) || continue
        render!(list, Attachment(PIECE_NUMBERS, NOTHING, false, nothing_there); depth = PIECE_DEPTHS, far = 1.0f0)
        draw!(core, group, area, true)
    end
    finish!(list)
    core.finished = true
    return list
end

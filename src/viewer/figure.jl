# # The figure
#
# The *figure description* says what a figure is: a tree of parts, each with a number. A message puts one part, which
# replaces the part that had its number, or removes one. In words instead of bytes, these three messages draw 1,000 markers
# in scene 3, and `describe` in WgpuMakie writes them:
#
#     put array     number 7    type f32    width 3    size [1000]    bytes …
#     put plot      number 12   kind shapes    scene 3    order 1
#                   attributes: position = array 7    color = [0.1, 0.4, 0.8, 1]    size = [9, 9]
#     put figure    size [600, 450]    scenes [1, 3]
#
# The parts of a figure are its scenes, each a rectangle with a camera, its plots and its arrays. The bytes of an array go
# straight from the message to the graphics card, and the core keeps only what it says here:

# An array on the graphics card. `size` is the number of its values, the two sides of a picture, or one side of a volume and
# the product of the two others. `made` counts how often
# its buffer was made anew, because the plots that use it then need the new one. A `buffer` of 0 means that there is none.
mutable struct ArrayPart
    buffer::UInt32
    source::Source
    size::NTuple{2, Int}
    dims::Int
    bytes::Int
    made::Int
end
ArrayPart() = ArrayPart(0, ONE_VALUE, (0, 0), 0, 0, 0)
Base.length(array::ArrayPart) = array.size[1] * array.size[2]

# The distances along a dashed line, and the three computations that find them: see `lengths.wgsl`. `count` is the number of
# points that the buffer has room for.
mutable struct Lengths
    const buffer::UInt32
    count::Int
    const groups::NTuple{3, UInt32}
    pipelines::NTuple{3, UInt32}
end

# The ticks of an axis, as `Ticks` in WgpuMakie's `names.jl` explains them.
struct Ticks
    limits::NTuple{2, Float64}
    place::NTuple{2, Float64}
    across::NTuple{2, Float64}
    vertical::Bool
    scale::Int
    values::Vector{Float64}
    counts::Vector{Int}
    keys::Vector{Int}
end
const NO_TICKS = Ticks((0, 0), (0, 0), (0, 0), false, 0, Float64[], Int[], Int[])

# How a plot appears, disappears, or turns into one that it can't be mixed with: see `part_change` in WgpuMakie's `names.jl`.
@enum Change FADES SHRINKS MELTS WRITES
const CHANGES = ("fade", "shrink", "melt", "write")

# A plot. `values` are its attributes with one value, as the shader gets them, and `arrays` the numbers of the arrays of the
# others, or 0. The rest is what the core made for it on the graphics card: `drawn_with` is the sum of `made` of its
# arrays when `group` was made.
mutable struct Plot
    exists::Bool
    kind::Int
    # A number made from its name, or 0.
    name::UInt64
    scene::Int
    order::Int
    visible::Bool
    overdraw::Bool
    opaque::Bool
    # Whether it is see-through in whichever order the plots come: see `draw_transparent!`.
    see_through::Bool
    # How high the plot lies in its scene.
    height::Float32
    # A number that changes with the letters or markers of the plot, and its ticks: see `between.jl`.
    letters::Int
    # How many strings a text has.
    strings::Int
    change::Change
    ticks::Ticks
    const values::Vector{Float32}
    const arrays::Vector{UInt32}
    changed::Bool
    pipeline::UInt32
    group::UInt32
    drawn_with::Int
    const uniform::UInt32
    lengths::Lengths
end

# A scene: `area` is its left and bottom edge, its width and its height, in units of the figure. `shown` is the part of it
# that shows, which is smaller for a scene in a `ScrollArea`. `z` is how high it lies.
mutable struct Scene
    exists::Bool
    name::UInt64
    parent::Int
    area::NTuple{4, Float32}
    shown::NTuple{4, Float32}
    color::NTuple{4, Float32}
    clear::Bool
    visible::Bool
    z::Float32
    projection::NTuple{16, Float32}
    projectionview::NTuple{16, Float32}
    ambient::NTuple{3, Float32}
    # `LIGHT` numbers for each light, as `put_lights!` in WgpuMakie explains them.
    lights::Vector{Float32}
    # The scene that starts its group: see `draw_groups!`.
    group::Int
    changed::Bool
    # Whether the buffer `uniform` exists.
    made::Bool
    const uniform::UInt32
    const plots::Vector{Int}
end

# The scenes that share their depths, by the scene that starts the group, or the plots high above the whole figure: see
# `draw_groups!`.
struct Group
    scene::Int
    raised::Bool
end

"A figure as the core keeps it: its parts, each at the place of its number."
mutable struct Figure
    const arrays::Vector{ArrayPart}
    const plots::Vector{Plot}
    const scenes::Vector{Scene}
    # The scenes in the order in which they are drawn.
    const order::Vector{Int}
    # In the order in which they are drawn.
    const groups::Vector{Group}
    size::NTuple{2, Float32}
    # Whether the order of the plots has to be found again.
    sorted::Bool
    # Changes with each message about the figure.
    version::Int
end
Figure() = Figure(ArrayPart[], Plot[], Scene[], Int[], Group[], (0, 0), false, 0)

# An array that a shader mixes for each moment between two figures: its `uniform`, the numbers of values and the widths of the
# two arrays and of the mixed one, and the plot whose points it holds, or 0. See `between.jl`.
struct Mix
    uniform::UInt32
    group::UInt32
    pipeline::UInt32
    counts::NTuple{3, Int}
    widths::NTuple{3, Int}
    plot::Int
end

# Ticks that move with their axis, and the buffers for their points and for how much of each shows. `alone` tells that the
# other figure lacks the axis. A tick that `shrinks` gets shorter when it disappears.
struct MovingTicks
    points::UInt32
    presence::UInt32
    own::Ticks
    other::Ticks
    is_first::Bool
    alone::Bool
    shrinks::Bool
end

# The figure between two states. `scenes` and `plots` say which part of the first and of the second state each part of `figure`
# comes from, with 0 for none. `versions` are those of the two states when it was made.
mutable struct Between
    figure::Figure
    first::Int
    second::Int
    versions::NTuple{2, Int}
    const scenes::Vector{NTuple{2, Int}}
    const plots::Vector{NTuple{2, Int}}
    const mixes::Vector{Mix}
    const ticks::Vector{MovingTicks}
    # What it has on the graphics card.
    const buffers::Vector{UInt32}
    const groups::Vector{UInt32}
end
Between() = Between(Figure(), 0, 0, (0, 0), [], [], [], [], [], [])

"""
The core of the viewer. `read!` a figure description, and then write a picture of it with `draw!`:

```julia
core = Core()
read!(core, bytes, 1)
draw!(core, width, height, px_per_unit)      # returns the commands for the host
```

A core can hold several figures, its *states*, and draw any moment between two of them: see [`draw_between!`](@ref).
"""
mutable struct Core
    # The figure that is drawn, and all that the core was told about.
    figure::Figure
    const states::Vector{Figure}
    between::Between
    const commands::Commands
    # The pipelines that exist, each by the kind, the features and the arrays that its shader is for.
    const pipelines::Dict{UInt64, UInt32}
    next::UInt32
    # The size of the picture in pixels, and the pixels of a unit of the figure.
    size::NTuple{2, Int}
    px::Float32
    # The size of the textures for see-through plots, which exist once a figure has one.
    sum_size::NTuple{2, Int}
    # The size of the last picture of numbers.
    numbers_size::NTuple{2, Int}
    # Whether `commands` are complete, so that the next ones start a new list.
    finished::Bool
    # Lists that are written over again and again, so that a picture allocates nothing.
    const shader::Vector{UInt8}
    const numbers::Vector{Float32}
    const resources::Vector{UInt32}
    const sources::Vector{Source}
    const bindings::Vector{Binding}
end
Core() = (figure = Figure(); Core(figure, Figure[figure], Between(), Commands(), Dict{UInt64, UInt32}(), FIRST_FREE, (0, 0), 0, (0, 0), (0, 0), false, UInt8[], Float32[], UInt32[], Source[], Binding[]))

# The list of commands, empty if the last one was complete.
function open_list!(core::Core)
    core.finished && empty!(core.commands)
    core.finished = false
    return core.commands
end

# The ids of the textures that the core draws on, and the first id for all else.
const PICTURE_COLORS, PICTURE_DEPTHS, PIECE_NUMBERS, PIECE_DEPTHS, SUM_COLORS, SUM_HIDES, TOGETHER_GROUP, FIRST_FREE = ntuple(UInt32, 8)
new_id!(core::Core) = (id = core.next; core.next += UInt32(1); id)

# ## Reading the parts

"""
    read!(core, bytes, state = 1, first = 1, last = length(bytes)) -> commands

Read the messages in `bytes`, one after the other. They are about the figure `state`, where a new one is the next number. The
commands fill buffers from the arrays that belong to these messages. Run them before the next call of `read!` or `draw!`, which
starts a new list.
"""
function read!(core::Core, bytes, state::Int = 1, first::Int = 1, last::Int = length(bytes))
    open_list!(core)
    while length(core.states) < state
        push!(core.states, Figure())
    end
    core.figure = core.states[state]
    core.figure.version += 1
    r = Reader(bytes, first)
    while r.at <= last
        ## A frame starts with its length in bytes.
        r.at += 4
        read_message!(core, r)
    end
    core.finished = true
    return core.commands
end

# A message is a map whose first entry, `op`, says what it does.
function read_message!(core::Core, r::Reader)
    count = map!(r)
    text!(r)
    op = text!(r)
    count -= 1
    if is(r, op, "batch")
        text!(r)
        for _ in 1:list!(r)
            read_message!(core, r)
        end
    elseif is(r, op, "put_array")
        read_array!(core, r)
    elseif is(r, op, "put_plot")
        read_plot!(core, r, count)
    elseif is(r, op, "put_scene")
        read_scene!(core, r, count)
    elseif is(r, op, "put_figure")
        read_figure!(core, r, count)
    elseif is(r, op, "remove_array")
        text!(r)
        remove_array!(core, whole!(r))
    elseif is(r, op, "remove_plot")
        text!(r)
        remove_plot!(core, whole!(r))
    elseif is(r, op, "remove_scene")
        text!(r)
        scene = core.figure.scenes[whole!(r)]
        scene.exists = false
    else
        for _ in 1:count
            text!(r)
            skip!(r)
        end
    end
    return nothing
end

function read_figure!(core::Core, r::Reader, count::Int)
    figure = core.figure
    for _ in 1:count
        field = text!(r)
        if is(r, field, "size")
            list!(r)
            figure.size = (Float32(number!(r)), Float32(number!(r)))
        elseif is(r, field, "scenes")
            empty!(figure.order)
            for _ in 1:list!(r)
                push!(figure.order, whole!(r))
            end
        else
            skip!(r)
        end
    end
    figure.sorted = false
    return nothing
end

# The part with this number. A new number is the next one, or one that was removed.
function array_part!(figure::Figure, number::Int)
    while length(figure.arrays) < number
        push!(figure.arrays, ArrayPart())
    end
    return figure.arrays[number]
end

# The fields of an array come in this order: `number`, `width`, `size` and `dtype`. The host has its values.
function read_array!(core::Core, r::Reader)
    text!(r)
    number = whole!(r)
    array = array_part!(core.figure, number)
    text!(r)
    width = whole!(r)
    text!(r)
    array.dims = list!(r)
    first, others = whole!(r), 1
    for _ in 2:array.dims
        others *= whole!(r)
    end
    array.size = (first, others)
    text!(r)
    type = text!(r)
    element = is(r, type, "f32") ? DECIMAL : is(r, type, "u32") ? WHOLE : BYTES
    array.source = Source(element, width)
    bytes = width * first * others * (element == BYTES ? 1 : 4)
    if array.buffer == 0 || array.bytes != bytes
        array.buffer == 0 && (array.buffer = new_id!(core))
        ## A buffer cannot be empty.
        buffer!(core.commands, array.buffer, max(bytes, 4), STORAGE | INDEX)
        array.bytes = bytes
        array.made += 1
    end
    bytes > 0 && fill!(core.commands, array.buffer, number, bytes)
    return nothing
end
function remove_array!(core::Core, number::Int)
    array = core.figure.arrays[number]
    array.buffer == 0 || drop_buffer!(core.commands, array.buffer)
    array.buffer = 0
    return nothing
end

function find_kind(r::Reader, name::Text)
    for i in 1:length(KINDS)
        is(r, name, KINDS[i].name) && return i
    end
    return 0
end

function new_plot!(core::Core, kind::Int)
    lengths = Lengths(new_id!(core), 0, (new_id!(core), new_id!(core), new_id!(core)), (0, 0, 0))
    count = length(KINDS[kind].attributes)
    return Plot(true, kind, 0, 0, 0, true, false, false, false, 0, 0, 0, FADES, NO_TICKS, zeros(Float32, 4 * KINDS[kind].rows), zeros(UInt32, count),
        true, 0, new_id!(core), 0, new_id!(core), lengths)
end

# The fields of a plot. `number` and `kind` come first, and `attributes` last.
function read_plot!(core::Core, r::Reader, count::Int)
    figure = core.figure
    text!(r)
    number = whole!(r)
    text!(r)
    kind = find_kind(r, text!(r))
    while length(figure.plots) < number
        push!(figure.plots, new_plot!(core, kind))
        figure.plots[end].exists = length(figure.plots) == number
    end
    plot = figure.plots[number]
    plot.exists && plot.kind == kind || (plot = figure.plots[number] = new_plot!(core, kind))
    order, scene = plot.order, plot.scene
    plot.ticks = NO_TICKS
    plot.strings = 0
    plot.change = FADES
    for _ in 3:count
        field = text!(r)
        if is(r, field, "scene")
            plot.scene = whole!(r)
        elseif is(r, field, "name")
            plot.name = name!(r)
        elseif is(r, field, "letters")
            plot.letters = whole!(r)
        elseif is(r, field, "change")
            plot.change = change!(r)
        elseif is(r, field, "strings")
            plot.strings = whole!(r)
        elseif is(r, field, "ticks")
            plot.ticks = read_ticks!(r)
        elseif is(r, field, "order")
            plot.order = whole!(r)
        elseif is(r, field, "visible")
            plot.visible = is_true!(r)
        elseif is(r, field, "overdraw")
            plot.overdraw = is_true!(r)
        elseif is(r, field, "opaque")
            plot.opaque = is_true!(r)
        elseif is(r, field, "see_through")
            plot.see_through = is_true!(r)
        elseif is(r, field, "attributes")
            read_attributes!(plot, KINDS[kind], r)
        else
            skip!(r)
        end
    end
    plot.values[4 * KINDS[kind].places[KINDS[kind].roles.number] + 1] = Float32(number)
    plot.height = plot.values[4 * KINDS[kind].places[KINDS[kind].roles.model] + 15]
    plot.changed = true
    figure.sorted = false
    return nothing
end

function change!(r::Reader)
    name = text!(r)
    for i in 1:length(CHANGES)
        is(r, name, CHANGES[i]) && return Change(i - 1)
    end
    return FADES
end

# A number made from a text, which other texts practically never give.
function name!(r::Reader)
    text = text!(r)
    name = 0xcbf29ce484222325
    for i in 1:text.count
        name = (name ⊻ byte(r.source, text.first + i - 1)) * 0x00000100000001b3
    end
    return name
end

# The fields of the ticks come in the order of `Ticks`.
function read_ticks!(r::Reader)
    map!(r)
    limits, place, across = pair!(r), pair!(r), pair!(r)
    text!(r)
    vertical = is_true!(r)
    text!(r)
    scale = whole!(r)
    text!(r)
    values = Float64[]
    for _ in 1:list!(r)
        push!(values, number!(r))
    end
    counts, keys = Int[], Int[]
    text!(r)
    for _ in 1:list!(r)
        push!(counts, whole!(r))
    end
    text!(r)
    for _ in 1:list!(r)
        push!(keys, whole!(r))
    end
    return Ticks(limits, place, across, vertical, scale, values, counts, keys)
end
pair!(r::Reader) = (text!(r); list!(r); (number!(r), number!(r)))

function read_attributes!(plot::Plot, kind::Kind, r::Reader)
    for i in 1:length(kind.attributes)
        plot.arrays[i] = 0
        first = 4 * kind.places[i]
        for k in 1:4
            plot.values[first + k] = kind.attributes[i].value[k]
        end
    end
    for _ in 1:map!(r)
        name = text!(r)
        for i in 1:length(kind.attributes)
            attribute = kind.attributes[i]
            is(r, name, attribute.name) || continue
            if is_map(peek(r))
                map!(r)
                text!(r)
                plot.arrays[i] = whole!(r)
            else
                numbers!(r, plot.values, 4 * kind.places[i] + 1, attribute.width)
            end
            name = Text(0, 0)
            break
        end
        name.first == 0 || skip!(r)
    end
    return nothing
end

function remove_plot!(core::Core, number::Int)
    plot = core.figure.plots[number]
    plot.exists || return nothing
    plot.exists = false
    drop_group!(core.commands, plot.group)
    drop_buffer!(core.commands, plot.uniform)
    if plot.lengths.count > 0
        foreach(group -> drop_group!(core.commands, group), plot.lengths.groups)
        drop_buffer!(core.commands, plot.lengths.buffer)
    end
    core.figure.sorted = false
    return nothing
end

function floats!(r::Reader, ::Val{N}) where {N}
    list!(r)
    return ntuple(_ -> Float32(number!(r)), Val(N))
end
const NO_MATRIX = ntuple(_ -> 0.0f0, 16)
new_scene!(core::Core) =
    Scene(false, 0, 0, (0, 0, 0, 0), (0, 0, 0, 0), (0, 0, 0, 0), false, true, 0, NO_MATRIX, NO_MATRIX, (0, 0, 0), Float32[], 0, true, false, new_id!(core), Int[])

function read_scene!(core::Core, r::Reader, count::Int)
    figure = core.figure
    text!(r)
    number = whole!(r)
    while length(figure.scenes) < number
        push!(figure.scenes, new_scene!(core))
    end
    scene = figure.scenes[number]
    scene.exists = true
    for _ in 2:count
        field = text!(r)
        if is(r, field, "name")
            scene.name = name!(r)
        elseif is(r, field, "parent")
            scene.parent = whole!(r)
        elseif is(r, field, "area")
            scene.area = floats!(r, Val(4))
        elseif is(r, field, "shown")
            scene.shown = floats!(r, Val(4))
        elseif is(r, field, "color")
            scene.color = floats!(r, Val(4))
        elseif is(r, field, "clear")
            scene.clear = is_true!(r)
        elseif is(r, field, "visible")
            scene.visible = is_true!(r)
        elseif is(r, field, "z")
            scene.z = Float32(number!(r))
        elseif is(r, field, "projection")
            scene.projection = floats!(r, Val(16))
        elseif is(r, field, "projectionview")
            scene.projectionview = floats!(r, Val(16))
        elseif is(r, field, "ambient")
            scene.ambient = floats!(r, Val(3))
        elseif is(r, field, "lights")
            empty!(scene.lights)
            for _ in 1:list!(r)
                push!(scene.lights, Float32(number!(r)))
            end
        else
            skip!(r)
        end
    end
    scene.changed = true
    return nothing
end

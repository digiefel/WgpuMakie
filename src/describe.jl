# # The figure description
#
# The viewer draws a *figure description*: a tree of parts that says what the figure is. `figure.jl` in the folder
# `viewer` shows its messages. This file writes them from a Makie figure:
#
#     Makie figure ──▶ scenes, plots and their arrays, each with a number ──▶ messages in a `Batch`
#
# A second description of the same figure has only what changed: `describe!` leaves out each scene, plot and array that the
# viewer has. Makie tells which plots changed, so an update reads only those.

# An attribute with a value for each point, or a picture. `width` numbers of type `T` make one value. `version` changes
# with the values.
struct Many{T, A <: AbstractArray}
    values::A
    width::Int
    version::UInt64
end
Many{T}(values::A, width, version) where {T, A} = Many{T, A}(values, width, version)

# The outlines of letters and markers of a figure, one after the other: see `shapes.wgsl`. `places` says where each begins,
# by the hash that Makie gives a letter or marker.
struct Outlines
    values::Vector{Float32}
    places::Dict{UInt32, Int}
end
# A plot as the viewer has it: its number and its place in the figure. Makie sets `changed` through `listener` when it
# changes an attribute. `shows` is false for a plot with nothing to draw, which has no number.
mutable struct KnownPlot
    const plot::AbstractPlot
    number::UInt32
    scene::UInt32
    order::Int
    shows::Bool
    @atomic changed::Bool
    listener::Any
    # The last message about it.
    const message::Vector{UInt8}
end
function KnownPlot(plot, description)
    known = KnownPlot(plot, 0, 0, 0, false, true, nothing, UInt8[])
    ## Before the listener of Makie, which removes most of the names.
    known.listener = on(_ -> (@atomic known.changed = true; mark!(description)), plot.attributes.onchange; priority = 1000)
    return known
end

"""
    Description(; transitions = false, tell = Returns(nothing))

What the viewer knows of a figure: the number of each scene and plot, and the version of each array. See
[`describe!`](@ref). With `transitions`, it also gets what it needs to turn the figure into another one: the names of the
parts, the values of ticks, and the strings of texts. When something in the figure changes, `changed` becomes
true and Makie calls `tell()`, on the thread that changes it. The next `describe!` finds what it was. Makie tells about every change but
one: a new scene without plots.
"""
mutable struct Description
    const batch::Batch
    const scenes::Dict{UInt64, UInt32}
    const plots::Dict{UInt64, KnownPlot}
    # The last message about each scene, and about the figure itself, which has the number 0.
    const sent::Dict{UInt32, Vector{UInt8}}
    # The number and the version of each array, by the id of its plot and the name of its attribute.
    const arrays::Dict{Tuple{UInt64, String}, Tuple{UInt32, UInt64}}
    # The arrays that the last messages are about, by their numbers. The graphics card gets their values straight from Makie.
    const new_arrays::Dict{UInt32, Many}
    # The numbers that removed parts had, and the highest number so far, for each kind of part.
    const free::Dict{Symbol, Vector{UInt32}}
    const highest::Dict{Symbol, UInt32}
    const outlines::Outlines
    # The names of the parts, and the axis of each plot of ticks. All are found again when a new part comes.
    const names::Names
    const ticks::Dict{UInt64, Makie.LineAxis}
    # The number of each animation, and the versions of it and of its parameters, by the id of its plot.
    const animations::Dict{UInt64, NTuple{3, UInt64}}
    # The scenes that the browser can move before Makie does, by the id of the scene: see `find_movable!`.
    const movable::Dict{UInt64, NTuple{4, UInt32}}
    # The same for the scenes whose contents scroll: see `scroll_limits`.
    const scrolls::Dict{UInt64, Vector{Float32}}
    # The number of the last step of the user's fingers that the figure has, and of the last one that the browser was told.
    steps::Int
    answered::Int
    transitions::Bool
    # What smooths the edges: see `ScreenConfig`.
    fxaa::Bool
    aaa::Bool
    gbaa::Bool
    # Whether each pixel gets four colors.
    msaa::Bool
    # Whether lines and see-through markers in 2D are drawn from their newest piece on.
    ftbc::Bool
    # The transition that the next messages start: see `play!`.
    play::Any
    @atomic changed::Bool
    const tell::Any
    # What listens to each scene, by the id of the scene.
    const listeners::Dict{UInt64, Vector{Any}}
    # The scenes in which the blocks of the figure draw their own parts, such as the frame, the ticks and the grid of an axis, by the id of the scene.
    const decorations::Set{UInt64}
end

Description(; transitions = false, fxaa = true, aaa = true, gbaa = true, msaa = false, ftbc = false, tell = Returns(nothing)) = Description(Batch(), Dict{UInt64, UInt32}(), Dict{UInt64, KnownPlot}(), Dict{UInt32, Vector{UInt8}}(), Dict(OUTLINES => (UInt32(1), UInt64(0))),
    Dict{UInt32, Many}(),
    Dict(kind => UInt32[] for kind in (:scene, :plot, :array, :animation)), Dict{Symbol, UInt32}(:scene => 0, :plot => 0, :array => 1, :animation => 0), Outlines(Float32[], Dict{UInt32, Int}()), Names(), Dict{UInt64, Makie.LineAxis}(), Dict{UInt64, NTuple{3, UInt64}}(), Dict{UInt64, NTuple{4, UInt32}}(), Dict{UInt64, Vector{Float32}}(), 0, 0, transitions, fxaa, aaa, gbaa, msaa, ftbc, nothing, true, tell, Dict{UInt64, Vector{Any}}(), Set{UInt64}())

# The place in `arrays` of the outlines, which all plots of the figure share. They are always there, as array 1.
const OUTLINES = (UInt64(0), "outlines")

# The number of a new part: one that is free again, or the next one. The numbers start at 1 without gaps, because the core
# keeps the parts in lists.
function new_number!(description::Description, kind::Symbol)
    free = description.free[kind]
    return isempty(free) ? (description.highest[kind] += UInt32(1)) : pop!(free)
end

"""
    describe(figure, shader = Shader()) -> Vector{UInt8}

The description of `figure` as bytes, from which a browser draws it without Makie, and turns it into another figure that it
has the description of. `shader` says how its plots get there from the other figure: see [`Shader`](@ref). An animation that [`play!`](@ref) started
runs in the browser too. The arrays follow the messages:

    ┌─────────┬──────────┬────────────────────────────┬────────────────────────────┐
    │ how long│ messages │ array 1: number, how long, │ array 2: number, how long, │ …
    │ they are│          │          values            │          values            │
    └─────────┴──────────┴────────────────────────────┴────────────────────────────┘

The numbers and lengths have 4 bytes each, with the lowest one first.
"""
function describe(figure, shader = Shader())
    shader, figure = Shader(shader), Makie.get_figure(figure)
    is_animation(shader) && throw(ArgumentError("Start an animation with `play!(figure, shader)` before you describe the figure."))
    check_parts(shader, figure)
    description = Description(; transitions = true)
    return @lock FIGURE_LOCK begin
        Makie.update_state_before_display!(figure)
        set_transitions!(figure, shader)
        try
            with_arrays(describe!(description, figure), description.new_arrays)
        finally
            clear_transitions!(figure)
            forget!(description)
        end
    end
end
function with_arrays(messages, arrays)
    file = Vector{UInt8}(messages)
    for (number, many) in arrays
        bytes = array_bytes(many)
        append!(file, reinterpret(UInt8, [htol(number), htol(UInt32(length(bytes)))]), bytes)
    end
    return file
end
function array_bytes(many::Many)
    bytes = Vector{UInt8}(undef, Desktop.count_bytes(many))
    GC.@preserve bytes Desktop.copy_part!(pointer(bytes), many, 0, length(bytes))
    return bytes
end

"""
    describe!(description, figure) -> bytes

Write the parts of `figure` that changed since the last call with `description`. The bytes stay valid until the next call.
`description.new_arrays` then has the arrays that they are about.
"""
function describe!(description::Description, figure::Union{Makie.Figure, Makie.FigureAxisPlot})
    figure = Makie.get_figure(figure)
    Makie.update_state_before_display!(figure)
    root = Makie.get_scene(figure)
    empty!(description.decorations)
    foreach(block -> push!(description.decorations, objectid(block.blockscene)), figure.content)
    return describe!(description, root; figure)
end
# `figure` gives the parts better names than the scene alone.
function describe!(description::Description, root::Scene; over = (), figure = nothing)
    find_names!(() -> take_names!(description, root, figure), description, root)
    return describe_scenes!(description, root, over)
end
take_names!(description::Description, root::Scene, ::Any) = merge!(description.names, part_names(root))
function take_names!(description::Description, root::Scene, figure::Makie.Figure)
    merge!(description.names, part_names(figure, root))
    merge!(description.ticks, plots_with_ticks(figure))
    return
end

# Call `find!` if a part of the figure has no name yet.
function find_names!(find!, description::Description, root::Scene)
    description.transitions || return
    has_name(part) = haskey(description.names, UInt64(objectid(part)))
    plots_have(plots) = all(plot -> has_name(plot) && plots_have(plot.plots), plots)
    scenes_have(scene) = has_name(scene) && plots_have(scene.plots) && all(scenes_have, scene.children)
    scenes_have(root) && return
    empty!(description.names)
    empty!(description.ticks)
    find!()
    return
end

# Parts of the viewer can lie `over` the figure, such as the tools. `scene_over` gives the scene of each.
function describe_scenes!(description::Description, root::Scene, over = ())
    batch = empty!(description.batch)
    empty!(description.new_arrays)
    @atomic description.changed = false
    isnothing(description.play) || put_play!(batch, description.play...)
    description.play = nothing
    if description.steps != description.answered
        message = open_message!(batch, "answer")
        field!(batch, "steps", UInt32(description.steps))
        close!(batch, message)
        description.answered = description.steps
    end
    scenes, plots = UInt32[], Set{UInt64}()
    @lock FIGURE_LOCK begin
        put_scenes!(description, root, 0, scenes, plots)
        foreach(part -> put_scenes!(description, scene_over(part, root, !isempty(batch)), 0, scenes, plots), over)
    end
    remove_missing!(description, scenes, plots)
    put_array!(description, OUTLINES, all_outlines(description))
    put_if_new!(batch, last_message(description, UInt32(0))) do
        message = open_message!(batch, "put_figure")
        floats!(batch, "size", widths(Makie.viewport(root)[]), 2)
        name!(batch, "scenes")
        list!(batch, length(scenes))
        foreach(number -> value!(batch, number), scenes)
        close!(batch, message)
    end
    return frame(batch)
end

last_message(description::Description, scene::UInt32) = get!(() -> UInt8[], description.sent, scene)
# Write one message with `put!`, and take it back if it is the same as the `last` one about this part.
function put_if_new!(put!, batch::Batch, last::Vector{UInt8})
    start, messages = batch.used, batch.messages
    put!()
    message = view(batch.bytes, (start + 1):batch.used)
    if message == last
        batch.used, batch.messages = start, messages
    else
        copy!(last, message)
    end
    return
end

# Remove what the figure no longer has.
function remove_missing!(description::Description, scenes, plots)
    for (id, known) in collect(description.plots)
        id in plots && continue
        off(known.listener)
        delete!(description.plots, id)
        known.shows && remove_part!(description, "remove_plot", :plot, known.number)
    end
    ## A plot that has nothing to draw any more has no animation and no arrays either. The animation goes first, because it uses the arrays.
    for id in collect(keys(description.animations))
        haskey(description.plots, id) && description.plots[id].shows && continue
        remove_animation!(description, id)
    end
    for ((id, name), (number, _)) in collect(description.arrays)
        (id, name) == OUTLINES && continue
        haskey(description.plots, id) && description.plots[id].shows && continue
        delete!(description.arrays, (id, name))
        remove_part!(description, "remove_array", :array, number)
    end
    for (id, number) in collect(description.scenes)
        number in scenes && continue
        delete!(description.scenes, id)
        foreach(off, pop!(description.listeners, id))
        delete!(description.sent, number)
        remove_part!(description, "remove_scene", :scene, number)
    end
    return
end
function remove_part!(description::Description, op, kind, number)
    message = open_message!(description.batch, op)
    field!(description.batch, "number", number)
    close!(description.batch, message)
    push!(description.free[kind], number)
    return
end

# From now on, the core plays the change from the figure that it shows to the one that the next messages describe: see `play.jl` of the core.
function put_play!(batch::Batch, seconds, ease)
    message = open_message!(batch, "play")
    field!(batch, "seconds", Float64(seconds))
    floats!(batch, "ease", ease, length(ease))
    close!(batch, message)
    return
end

# ## Scenes

# Put `scene`, its plots, and the scenes in it. `scenes` and `plots` collect what the figure has.
function put_scenes!(description::Description, scene::Scene, parent, scenes, plots)
    id = UInt64(objectid(scene))
    number = get!(() -> new_number!(description, :scene), description.scenes, id)
    get!(() -> listen(scene, description), description.listeners, id)
    push!(scenes, number)
    put_if_new!(() -> put_scene!(description.batch, scene, number, parent, get(description.names, id, nothing), get(description.movable, id, nothing), get(description.scrolls, id, nothing)), description.batch, last_message(description, number))
    order = Ref(0)
    foreach(plot -> put_plots!(description, scene, number, plot, order, plots), scene.plots)
    foreach(child -> put_scenes!(description, child, number, scenes, plots), scene.children)
    return
end

# What `put_scene!` reads. The graph of computations has the camera, the place and the lights.
function listen(scene::Scene, description)
    parts = Any[scene.compute.onchange, Makie.viewport(scene), scene.clear, scene.visible, scene.backgroundcolor, scene.transformation.model, scene.camera.projectionview]
    offset = scroll_offset(scene)
    isnothing(offset) || push!(parts, offset)
    return Any[on(_ -> mark!(description), part; priority = 1000) for part in parts]
end
mark!(description::Description) = (@atomic description.changed = true; description.tell(); nothing)

# How far the viewer moves the scene, and the scenes inside it, to the right and up. The contents of the
# scene stay the same, so a scroll sends one number. A camera with the field `scroll_offset`, such as that
# of a `ScrollArea` of Grafico, sets it.
scroll_offset(scene::Scene) = scroll_offset(Makie.cameracontrols(scene))
scroll_offset(camera) = hasproperty(camera, :scroll_offset) ? camera.scroll_offset : nothing
scene_offset(scene::Scene) = (offset = scroll_offset(scene); isnothing(offset) ? Vec2f(0) : Vec2f(offset[]))

function put_scene!(batch::Batch, scene::Scene, number, parent, name, moves, scrolls)
    area, shown = place_of(scene)
    message = open_message!(batch, "put_scene")
    field!(batch, "number", number)
    field!(batch, "parent", UInt32(parent))
    isnothing(name) || field!(batch, "name", name)
    floats!(batch, "area", area, 4)
    floats!(batch, "shown", shown, 4)
    color!(batch, "color", scene.backgroundcolor[])
    field!(batch, "clear", Bool(Makie.to_value(scene.clear)))
    field!(batch, "visible", Bool(Makie.to_value(scene.visible)))
    field!(batch, "z", Float32(scene.transformation.model[][3, 4]))
    floats!(batch, "projection", scene.camera.projection[], 16)
    floats!(batch, "projectionview", scene.camera.projectionview[], 16)
    isnothing(moves) || (name!(batch, "moves"); list!(batch, 4); foreach(group -> value!(batch, group), moves))
    isnothing(scrolls) || floats!(batch, "scrolls", scrolls, length(scrolls))
    put_lights!(batch, scene)
    close!(batch, message)
    return
end

# A light is 20 numbers. What it lacks is 0:
#
#     color   kind   place   first   direction   second   side     other side      kind
#     r g b    0     0 0 0     0       x y z        0     0 0 0 0   0 0 0 0        far away, like the sun
#     r g b   -1     0 0 0     0       x y z        0     0 0 0 0   0 0 0 0        the same, but it turns with the camera
#     r g b    1     x y z    a₁       0 0 0       a₂     0 0 0 0   0 0 0 0        a point that shines less far away
#     r g b    2     x y z   cos α     x y z      cos β   0 0 0 0   0 0 0 0        a cone with the inner angle α and the outer β
#     r g b    3     x y z     0       x y z        0     x y z 0   x y z 0        a rectangle
function put_lights!(batch::Batch, scene::Scene)
    color!(batch, "ambient", scene.compute[:ambient_color][], 3)
    lights = filter(light -> !isnothing(light_numbers(light)), Makie.get_lights(scene))
    name!(batch, "lights")
    list!(batch, 20length(lights))
    foreach(light -> foreach(value -> value!(batch, Float32(value)), light_numbers(light)), lights)
    return
end
light_numbers(light::Makie.AbstractLight) = nothing
light_numbers(light::Makie.DirectionalLight) = light_numbers(light.color, light.camera_relative ? -1 : 0; direction = normalize(light.direction))
light_numbers(light::Makie.PointLight) = light_numbers(light.color, 1; place = light.position, first = light.attenuation[1], second = light.attenuation[2])
light_numbers(light::Makie.SpotLight) =
    light_numbers(light.color, 2; place = light.position, first = cos(light.angles[1]), direction = normalize(light.direction), second = cos(light.angles[2]))
light_numbers(light::Makie.RectLight) =
    light_numbers(light.color, 3; place = light.position, direction = normalize(light.direction), sides = (light.u1, light.u2))
light_numbers(color, kind; place = Vec3f(0), first = 0, direction = Vec3f(0), second = 0, sides = (Vec3f(0), Vec3f(0))) =
    (red(color), green(color), blue(color), kind, place..., first, direction..., second, sides[1]..., 0, sides[2]..., 0)

# Where the scene is in the figure, and the part of it that shows: its left and bottom edge, its width and its height. A
# `ScrollArea` moves its scene, and shows only what stays in its own place.
function place_of(scene::Scene)
    shift, shown = Vec2f(0), nothing
    path = Scene[scene]
    while !isnothing(path[end].parent)
        push!(path, path[end].parent)
    end
    around = place = nothing
    for each in reverse(path)
        offset = scene_offset(each)
        if offset != Vec2f(0) && !isnothing(around)
            shown = isnothing(shown) ? around : intersect(shown, around)
        end
        shift += offset
        area = Rect2f(Makie.viewport(each)[])
        around = place = Rect2f(minimum(area) + shift, widths(area))
    end
    shown = isnothing(shown) ? place : intersect(place, shown)
    return (minimum(place)..., widths(place)...), (minimum(shown)..., max.(widths(shown), 0)...)
end

# ## Plots

function put_plots!(description::Description, scene::Scene, number, @nospecialize(plot::Plot), order, plots)
    if drawn_by_viewer(plot)
        id = UInt64(objectid(plot))
        push!(plots, id)
        known = get!(() -> KnownPlot(plot, description), description.plots, id)
        order[] += 1
        changed = @atomicswap known.changed = false
        ## The ticks of a plot can change without the plot.
        if changed || description.transitions || (known.scene, known.order) != (number, order[])
            known.scene, known.order = number, order[]
            put_plot!(description, scene, known)
        end
    end
    foreach(child -> put_plots!(description, scene, number, child, order, plots), plot.plots)
    return
end

# Stop to listen to the figure.
function forget!(description::Description)
    foreach(known -> off(known.listener), values(description.plots))
    foreach(listeners -> foreach(off, listeners), values(description.listeners))
    return
end

# Put a plot, or remove it if it has nothing to draw, because it is invisible or a text without letters. A browser gets the
# invisible ones too, because JavaScript can show them without Makie.
function put_plot!(description::Description, scene::Scene, known::KnownPlot)
    plot = known.plot
    attr = plot.attributes
    kind = nothing
    if attr[:visible][] || description.transitions
        add_computations!(scene, plot, attr)
        kind, attributes = plot_attributes(description, scene, plot, attr)
    end
    if isnothing(kind)
        known.shows && remove_part!(description, "remove_plot", :plot, known.number)
        known.shows = false
        return
    end
    if !known.shows
        known.number = new_number!(description, :plot)
        known.shows = true
        empty!(known.message)
    end
    append!(attributes, every_plot(attr))
    batch, id = description.batch, UInt64(objectid(plot))
    (; playing, painter) = animation_of(plot)
    is_current(description, playing, id) || remove_animation!(description, id)
    isnothing(playing) || (attributes = animated(playing, attributes))
    ## The outlines go last, when all plots have added theirs.
    foreach(((name, value),) -> name == "outlines" || put_array!(description, (id, name), value), attributes)
    ## Often only the values in its arrays are new.
    put_if_new!(() -> put_plot!(description, known, kind, attributes, playing, painter), batch, known.message)
    isnothing(playing) || put_animation!(description, playing, id)
    return
end
function put_plot!(description::Description, known::KnownPlot, kind, attributes, playing, painter)
    batch, plot = description.batch, known.plot
    attr, id = plot.attributes, UInt64(objectid(plot))
    message = open_message!(batch, "put_plot")
    field!(batch, "number", known.number)
    field!(batch, "kind", kind)
    field!(batch, "scene", known.scene)
    field!(batch, "order", UInt32(known.order))
    description.transitions && put_identity!(description, plot, id)
    put_painter!(batch, "painter", painter)
    if description.transitions
        transition = transition_of(plot)
        put_step!(batch, transition.step)
        put_painter!(batch, "passing", transition.painter)
        field!(batch, "visible", Bool(attr[:visible][]))
    end
    field!(batch, "overdraw", Bool(attr[:overdraw][]))
    by_name = Dict(attributes)
    field!(batch, "opaque", hides_background(plot, by_name))
    ## The cells of a heatmap and the pixels of an image have to stay sharp.
    field!(batch, "fxaa", description.fxaa && !(plot isa Union{Heatmap, Image}) && takes_fxaa(kind, plot))
    field!(batch, "msaa", description.msaa)
    ## The own parts of an axis or a legend are small and gain nothing.
    field!(batch, "ftbc", description.ftbc && !(objectid(Makie.parent_scene(plot)) in description.decorations))
    field!(batch, "aaa", description.aaa || plot isa Makie.Text)
    field!(batch, "gbaa", description.gbaa && !(plot isa Union{Heatmap, Image}))
    field!(batch, "transparency", Bool(attr[:transparency][]))
    plane = plane_of(kind, by_name)
    isnothing(plane) || !isnothing(playing) && leaves_plane(playing) || field!(batch, "plane", plane)
    list = open!(batch, "attributes")
    foreach(((name, value),) -> put_attribute!(description, id, name, value), attributes)
    close!(batch, list)
    close!(batch, message)
    return
end

# Whether the user lets `fxaa` smooth a plot. In Makie, lines and markers have `fxaa = false` unless the user sets it, because GLMakie smooths them in another
# way. So for them only an `fxaa = false` counts that the user gave to the plot, or to the plot that it is a part of, as the line of a `scatterlines!` is.
function takes_fxaa(kind, @nospecialize(plot))
    kind in ("lines", "shapes") || return Bool(value_or(plot.attributes, :fxaa, true))
    while plot.parent isa Plot && !(plot.parent isa Makie.PlotList)
        plot = plot.parent
    end
    return !haskey(plot.kw, :fxaa) || Bool(value_or(plot.attributes, :fxaa, true))
end

# What says which plot of another figure this one turns into, and how.
function put_identity!(description::Description, @nospecialize(plot), id)
    batch, attr = description.batch, plot.attributes
    ## The tools over the figure have no names.
    name = get(description.names, id, nothing)
    isnothing(name) || field!(batch, "name", name)
    line = get(description.ticks, id, nothing)
    field!(batch, "change", string(change_of(line, plot)))
    field!(batch, "letters", letters(attr))
    plot isa Makie.Text && field!(batch, "strings", UInt32(count(!isempty, attr[:text_blocks][])))
    ticks = isnothing(line) ? nothing : ticks_of(line, plot)
    isnothing(ticks) || put_ticks!(batch, ticks)
    return
end

# A number that changes with the letters of a text, or with the markers of a scatter plot.
function letters(attr)
    haskey(attr, :glyphindices) && return short_hash(attr[:glyphindices][])
    haskey(attr, :sdf_marker_shape) && attr[:sdf_marker_shape][] == 3 && return short_hash(attr[marker_name(attr)][])
    return UInt32(0)
end

function put_ticks!(batch::Batch, ticks::Ticks)
    map = open!(batch, "ticks")
    for name in fieldnames(Ticks)
        put_ticks!(batch, string(name), getfield(ticks, name))
    end
    close!(batch, map)
    return
end
put_ticks!(batch, name, value) = field!(batch, name, value)
function put_ticks!(batch, name, values::Vector)
    name!(batch, name)
    list!(batch, length(values))
    foreach(value -> value!(batch, value), values)
    return
end

# `Attribute[…]` says the type of a list, so that Julia doesn't search for it in each frame.
const Attribute = Pair{String, Any}

# An array goes in a message of its own, if the viewer lacks this version of it.
put_array!(description::Description, key, value) = nothing
function put_array!(description::Description, key, many::Many)
    known = get(description.arrays, key, nothing)
    isnothing(known) || known[2] != many.version || return
    number = isnothing(known) ? new_number!(description, :array) : known[1]
    description.arrays[key] = (number, many.version)
    has_values(many) && (description.new_arrays[number] = many)
    message = open_message!(description.batch, has_values(many) ? "put_array" : "make_array")
    field!(description.batch, "number", number)
    field!(description.batch, "width", UInt32(many.width))
    name!(description.batch, "size")
    list!(description.batch, ndims(many.values))
    foreach(count -> value!(description.batch, UInt32(count)), size(many.values))
    field!(description.batch, "dtype", type_name(number_type(many)))
    close!(description.batch, message)
    return
end

# Whether the viewer gets the values of an array. The others are `NoValues`: see `animations.jl`.
has_values(::Many) = true

# How the host reads an array: see `Desktop.fill_buffer!`.
number_type(::Many{T}) where {T} = T
value_bytes(many::Many{T}) where {T} = sizeof(T) * many.width
Desktop.count_bytes(many::Many) = value_bytes(many) * length(many.values)
function Desktop.copy_part!(to::Ptr{UInt8}, many::Many{T}, from, count) where {T}
    size = value_bytes(many)
    copy_parts!(Ptr{T}(to), view(many.values, (from ÷ size + 1):((from + count) ÷ size)), many.width)
    return
end
Desktop.memory(many::Many{T}) where {T} = plain_memory(T, many.values, many.width)

function put_attribute!(description, plot, name, ::Many)
    reference = open!(description.batch, name)
    field!(description.batch, "array", first(description.arrays[name == "outlines" ? OUTLINES : (plot, name)]))
    close!(description.batch, reference)
    return
end
put_attribute!(description, plot, name, value::Union{Bool, Number}) = field!(description.batch, name, Float32(value))
put_attribute!(description, plot, name, value) = floats!(description.batch, name, value, count_numbers(value))
count_numbers(value) = element_width(value)
count_numbers(::Colorant) = 4

# ## Attributes

const VERSION = Threads.Atomic{UInt64}(0)

# A number that changes whenever Makie computes one of the attributes `names` anew.
version(attr, names::Symbol...) = sum(name -> version(attr, name), names)
function version(attr, name::Symbol)
    node = Symbol(:version_of_, name)
    haskey(attr, node) || Makie.ComputePipeline.register_computation!(attr, [name], [node]) do _, _, _
        return (Threads.atomic_add!(VERSION, UInt64(1)),)
    end
    return attr[node][]::UInt64
end

# The attribute `name` of a plot: one value, or many if each point has its own.
each(attr, name::Symbol, width) = each(attr, name, attr[name][], width)
function each(attr, name, values::AbstractVector, width)
    Makie.is_scalar_attribute(values) && return values
    ## JavaScript can fill an empty plot, so its points also need the right number of coordinates.
    count = !isempty(values) ? min(width, element_width(first(values))) : values isa AbstractVector{<:Point2} ? 2 : width
    return Many{Float32}(values, count, version(attr, name))
end
each(attr, name, value, width) = value
# The largest number in a value or in many. A size can be missing or negative.
largest(value::Number) = isfinite(value) ? abs(Float32(value)) : 0.0f0
largest(values) = isempty(values) ? 0.0f0 : maximum(largest, values)

# What `EVERY_PLOT` in `kinds.jl` lists.
function every_plot(attr)
    attributes = Attribute[
        "model" => attr[haskey(attr, :model_f32c) ? :model_f32c : :model][],
        "space" => space_number(attr[:space][]),
        "depth_shift" => attr[:depth_shift][],
    ]
    count = Int(attr[:uniform_num_clip_planes][])
    if count > 0
        push!(attributes, "clip_planes" => Many{Float32}(attr[:uniform_clip_planes][][1:count], 4, version(attr, :uniform_clip_planes, :uniform_num_clip_planes)))
    end
    return attributes
end
space_number(space) = Float32(findfirst(==(Symbol(space)), (:data, :pixel, :relative, :clip)) - 1)

# The colors of a plot: one, one for each point, or a picture. A value gets its color from the colormap in the viewer.
colors(attr, name, color::Colorant) = color
colors(attr, name, colors::AbstractArray{<:Colorant}) = Many{UInt8}(colors, 4, version(attr, name))
colors(attr, name, values::AbstractArray{<:Real}) = Many{Float32}(values, 1, version(attr, name))
colors(attr, name, sampler::ShaderAbstractions.AbstractSampler) = colors(attr, name, sampler.data)
colors(attr, name, color) = rgbaf(color)

function plot_colors(attr)
    color = colors(attr, :scaled_color, plot_color(attr))
    attributes = Attribute["color" => color]
    return color isa Many{Float32} ? append!(attributes, colormap(attr)) : attributes
end
function colormap(attr)
    haskey(attr, :alpha_colormap) && !isnothing(attr[:scaled_colorrange][]) || return Attribute[]
    is_continuous = value_or(attr, :color_mapping_type, Makie.continuous) === Makie.continuous
    shown(name) = (color = value_or(attr, name, nothing); color isa Colorant ? color : RGBAf(0, 0, 0, 0))
    return Attribute[
        "colormap" => Many{UInt8}(many_colors(rgbaf.(attr[:alpha_colormap][]), is_continuous), 4, version(attr, :alpha_colormap)),
        "colorrange" => Vec2f(attr[:scaled_colorrange][]),
        "lowclip" => shown(:lowclip_color),
        "highclip" => shown(:highclip_color),
        "nan_color" => shown(:nan_color),
    ]
end
# A value takes the nearest color of the colormap, because each pixel of a large plot would lose time by mixing two. So a continuous colormap gets so
# many colors that two next to each other look the same.
function many_colors(colors, is_continuous)
    is_continuous && 1 < length(colors) < 512 || return colors
    steps = cld(511, length(colors) - 1)
    between(i, k) = weighted_color_mean(1 - k / steps, colors[i], colors[i + 1])
    return push!([between(i, k) for i in 1:(length(colors) - 1) for k in 0:(steps - 1)], colors[end])
end

# Whether each piece of the plot hides what is behind it. A color that shows nothing, such as Makie's default for missing
# values, leaves no trace, so it counts as well.
function hides_background(plot, attributes)
    haskey(attributes, "color") || return false
    ## Letters are small, so they keep soft edges.
    plot isa Makie.Text && return false
    get(attributes, "glowwidth", 0) > 0 && return false
    get(attributes, "strokewidth", 0) == 0 || is_opaque(attributes["strokecolor"]) || return false
    color = attributes["color"]
    color isa Many{Float32} || return is_opaque(color)
    return haskey(attributes, "colormap") && is_opaque(attributes["colormap"]) &&
        all(name -> Colors.alpha(attributes[name]) in (0, 1), ("lowclip", "highclip", "nan_color"))
end

# The least opacity in the colors of a plot. A point that shows nothing leaves no trace, so it doesn't count.
function faintest(attributes)
    color = attributes["color"]
    color isa Many{Float32} || return faintest(color)
    haskey(attributes, "colormap") || return 0.0f0
    return minimum(name -> faintest(attributes[name]), ("colormap", "lowclip", "highclip", "nan_color"))
end
faintest(color::Colorant) = (alpha = Float32(Colors.alpha(color)); alpha > 0 ? min(alpha, 1.0f0) : 1.0f0)
faintest(colors::Many) = minimum(faintest, colors.values; init = 1.0f0)

# The height of all points of a flat plot, as in a 2D axis, and what its markers add to it. `nothing` if the points have several heights or
# the markers are tilted. The core then knows that what comes later in such a plot is on top.
function plane_of(kind, attributes)
    kind in ("lines", "shapes", "triangles") || return nothing
    heights = (only_number(attributes["position"], 3), only_number(get(attributes, "marker_offset", 0.0f0), 3))
    ## A rotation within the plane has no x and y in its quaternion.
    is_tilted = kind == "shapes" && any(k -> only_number(attributes["rotation"], k) != 0, 1:2)
    return is_tilted || any(isnothing, heights) ? nothing : heights
end
# The `k`-th number of a value if all points have the same, and else `nothing`. One that is missing counts as 0.
only_number(value::Number, k) = k == 1 ? Float32(value) : 0.0f0
only_number(value::Union{Makie.VecTypes, Makie.Quaternion}, k) = k <= length(value) ? Float32(value[k]) : 0.0f0
only_number(value::Many, k) = value.width < k ? 0.0f0 : only_number(value.values, k)
function only_number(values::AbstractArray, k)
    ## A missing point may have any height.
    number(value) = isnan(value[k]) || isnan(value[1]) || isnan(value[2]) ? nothing : Float32(value[k])
    found = nothing
    for value in values
        own = number(value)
        isnothing(own) && continue
        isnothing(found) && (found = own)
        own == found || return nothing
    end
    return something(found, 0.0f0)
end
is_opaque(color::Colorant) = Colors.alpha(color) >= 1
is_opaque(colors::Many) = all(is_opaque, colors.values)

# ### Lines

add_computations!(scene, @nospecialize(plot), attr) = _ensure_clip_planes!(attr)
function add_computations!(scene, @nospecialize(plot::Union{Lines, LineSegments}), attr)
    haskey(attr, :uniform_pattern) || Makie.add_computation!(attr, :uniform_pattern, :uniform_pattern_length)
    return _ensure_clip_planes!(attr)
end

function plot_attributes(description, scene, @nospecialize(plot::Union{Lines, LineSegments}), attr)
    attributes = Attribute[
        "position" => each(attr, :positions_transformed_f32c, 3),
        "width" => each(attr, :uniform_linewidth, 1),
        "largest" => largest(attr[:uniform_linewidth][]),
        "cap" => Float32(_linecap_code(attr[:linecap][])),
        "segments" => plot isa LineSegments,
    ]
    pattern = attr[:uniform_pattern][]
    pattern isa ShaderAbstractions.AbstractSampler && (pattern = pattern.data)
    if pattern isa AbstractArray
        push!(attributes, "pattern" => Many{Float32}(vec(pattern), 1, version(attr, :uniform_pattern)))
        push!(attributes, "pattern_length" => attr[:uniform_pattern_length][])
    end
    append!(attributes, plot_colors(attr))
    covered = pattern isa AbstractArray ? count(<(0), pattern) / length(pattern) : 1
    push!(attributes, "faintest" => Float32(covered * faintest(Dict(attributes))))
    return "lines", attributes
end

# ### Markers and letters

function add_computations!(scene, @nospecialize(plot::Scatter), attr)
    haskey(attr, :sdf_marker_shape) || Makie.all_marker_computations!(attr, marker_name(attr))
    haskey(attr, :f32c_scale) || Makie.add_computation!(attr, scene, Val(:meshscatter_f32c_scale))
    return _ensure_clip_planes!(attr)
end
function add_computations!(scene, @nospecialize(plot::Makie.Text), attr)
    haskey(attr, :f32c_scale) || Makie.add_computation!(attr, scene, Val(:meshscatter_f32c_scale))
    return _ensure_clip_planes!(attr)
end

function markers(attr, markerspace, rotation)
    turned = attr[rotation][]
    return Attribute[
        "size" => each(attr, :quad_scale, 2),
        "offset" => each(attr, :quad_offset, 2),
        "marker_offset" => each(attr, :marker_offset, 3),
        "rotation" => turned isa Number ? Makie.to_rotation(Float32(turned)) : each(attr, rotation, 4),
        "markerspace" => markerspace,
        "scale" => Vec3f(attr[:f32c_scale][]),
        "transform_marker" => attr[:transform_marker][],
        "strokewidth" => _scalar_width_value(attr[:strokewidth][]),
        "glowwidth" => _scalar_width_value(attr[:glowwidth][]),
        "glowcolor" => rgbaf(attr[:glowcolor][]),
    ]
end

# The markers `FastPixel()` always face the camera, as in GLMakie: a rotation, a stroke and a glow don't change them.
fast_pixels(attr) = Attribute[
    "shape" => 6,
    "position" => each(attr, :positions_transformed_f32c, 3),
    "size" => each(attr, :quad_scale, 2),
    "marker_offset" => each(attr, :marker_offset, 3),
    "rotation" => Makie.Quaternionf(0, 0, 0, 1),
    "markerspace" => facing_camera(attr),
    "scale" => Vec3f(attr[:f32c_scale][]),
]
# A marker in the space of the data that faces the camera leaves out how the camera turned the data.
facing_camera(attr) = (number = space_number(attr[:markerspace][]); number == 0 ? 4.0f0 : number)

function plot_attributes(description, scene, @nospecialize(plot::Scatter), attr)
    if attr[:marker][] isa Makie.FastPixel
        attributes = append!(fast_pixels(attr), plot_colors(attr))
        return "shapes", push!(attributes, "faintest" => faintest(Dict(attributes)))
    end
    attributes = markers(attr, attr[:billboard][] ? facing_camera(attr) : space_number(attr[:markerspace][]), rotation_name(attr))
    push!(attributes, "position" => each(attr, :positions_transformed_f32c, 3))
    push!(attributes, "strokecolor" => colors(attr, :strokecolor, attr[:strokecolor][]))
    image = attr[:image][]
    if isnothing(image)
        append!(attributes, plot_colors(attr))
    else
        push!(attributes, "color" => colors(attr, :image, image), "interpolate" => 1, "region" => each(attr, :sdf_uv, 4))
    end
    marker, shape = attr[marker_name(attr)][], Int(attr[:sdf_marker_shape][])
    if marker isa Makie.BezierPath && marker == CIRCLE
        push!(attributes, "shape" => 0, "filled" => share_of_quad(attr[:atlas][], marker))
    elseif marker isa Makie.BezierPath && marker == SQUARE
        push!(attributes, "shape" => 1, "filled" => share_of_quad(attr[:atlas][], marker))
    elseif shape == 3
        push!(attributes, "shape" => 3, "outline" => outlines!(description.outlines, attr, marker_name(attr), :font), "outlines" => all_outlines(description))
        corners = marker isa AbstractVector ? Vec3f[] : triangles_of(attr[:atlas][], marker, attr[:font][])
        isempty(corners) || push!(attributes, "triangles" => Many{Float32}(corners, 3, version(attr, marker_name(attr), :font)))
    else
        push!(attributes, "shape" => shape)
    end
    push!(attributes, "faintest" => faintest_marker(Dict(attributes)))
    return "shapes", attributes
end
# The least opacity of a marker, which its stroke can have too. A glow fades out, and a picture can have any opacity, so there it isn't known.
function faintest_marker(attributes)
    attributes["glowwidth"] > 0 || haskey(attributes, "region") ? (return 0.0f0) : nothing
    return attributes["strokewidth"] == 0 ? faintest(attributes) : min(faintest(attributes), faintest(attributes["strokecolor"]))
end
# The formulas of these two take the graphics card far less time for each pixel than the curves of their outline.
const CIRCLE, SQUARE = Makie.to_spritemarker(:circle), Makie.to_spritemarker(:rect)
# Makie leaves room around the path of a marker in its rectangle.
share_of_quad(atlas, path) = 1 / maximum(Makie.bezierpath_pad_scale_factor(atlas, path))

function plot_attributes(description, scene, @nospecialize(plot::Makie.Text), attr)
    isempty(attr[:glyphindices][]) && return nothing, Attribute[]
    attributes = markers(attr, space_number(attr[:markerspace][]), :text_rotation)
    push!(attributes,
        "position" => each(attr, :per_char_positions_transformed_f32c, 3),
        "color" => colors(attr, :text_color, attr[:text_color][]),
        "strokecolor" => colors(attr, :text_strokecolor, attr[:text_strokecolor][]),
        "shape" => 3,
        "outline" => outlines!(description.outlines, attr, :glyphindices, :font_per_char),
        "outlines" => all_outlines(description),
    )
    ## The labels of ticks move with their axis, so they don't melt. A text with more strings than the limit is written instead.
    if description.transitions && !haskey(description.ticks, objectid(plot)) && count(!isempty, attr[:text_blocks][]) <= MOST_STRINGS
        places = Dict(attributes)["outline"]
        changes = version(attr, :marker_offset, :quad_offset, :quad_scale, :glyphindices, :text_blocks, :text_rotation)
        push!(attributes, "strings" => Many{Float32}(strings(attr, places.values, description.outlines.values), 1, changes))
    end
    return "shapes", attributes
end

# How many strings a text can have to melt. Their levels take a moment to compute.
const MOST_STRINGS = 50
# The strings of a text, for `melting.wgsl`, which explains the numbers.
function strings(attr, places, outlines)
    blocks = filter(!isempty, attr[:text_blocks][])
    sizes, corners, shifts, turns = attr[:quad_scale][], attr[:quad_offset][], attr[:marker_offset][], attr[:text_rotation][]
    heads, letters = Float32[length(blocks)], Float32[]
    first_letter = 1 + (8 + LEVEL_COLUMNS * LEVEL_SIZES) * length(blocks)
    for block in blocks
        area, long = 0.0f0, 0.0f0
        low, high = Vec2f(Inf), Vec2f(-Inf)
        start = first_letter + length(letters)
        for i in block
            size = Vec2f(Makie.sv_getindex(sizes, i))
            ## `marker_offset` is where the letter is after the text was turned.
            shift = inv(Makie.to_rotation(Makie.sv_getindex(turns, i))) * Vec3f(Makie.sv_getindex(shifts, i))
            corner = Vec2f(Makie.sv_getindex(corners, i)) + Vec2f(shift[1], shift[2])
            append!(letters, (corner..., size..., places[i]))
            minimum(size) > 0 && (low = min.(low, corner); high = max.(high, corner + size))
            ink = ink_of(outlines, places[i], size)
            area += ink[1]
            long += ink[2]
        end
        append!(heads, (first(block) - 1, start, length(block), low..., high..., 2area / max(long, 1.0f-6)))
        append!(heads, levels(outlines, view(letters, (start - first_letter + 1):length(letters)), low, high))
    end
    return append!(heads, letters)
end

# The area and the length of an outline that is drawn at this size.
function ink_of(outlines, place, size)
    count = Int(outlines[place + 1])
    area, long = 0.0f0, 0.0f0
    for k in 0:(count - 1)
        at = place + FIRST_PIECE + 6k
        a, c, b = (Vec2f(outlines[at + 2j + 1], outlines[at + 2j + 2]) .* size for j in 0:2)
        turn(p, q) = p[1] * q[2] - q[1] * p[2]
        ## The curve lies between the line from its start to its end and the two lines by its control point.
        area += turn(a, b) / 6 + (turn(a, c) + turn(c, b)) / 3
        long += norm(b - a)
    end
    return abs(area), long
end

# ### How heavy a melting text looks
#
# `melting.wgsl` turns letters into drops: it computes for each pixel which share of its surroundings is ink, and where that is
# more than a *level*, there is liquid. The drops look as heavy as the letters if they cover as much, so the level depends on
# how thick and how close the letters are. To find it, look at many places in a part of the string, and count how many have how
# much ink:
#
#     places    ▌
#               ▌ ▖         ┊ the places with more ink than this
#               ▌ ▌ ▖     ▗ ┊ ▗ ▖ ▖    are as many as all the ink fills
#               ▌ ▌ ▌ ▌ ▌ ▌ ┊ ▌ ▌ ▌
#     ink       0          level    1
#
# One level for the whole string would swallow a thin letter beside thick ones, so there is one for each of LEVEL_COLUMNS places
# along the string, and for each of LEVEL_SIZES sizes of the drops. The shader has the same numbers.
# ROWS is how many rows of places cover the height of a string.
const LEVEL_COLUMNS, LEVEL_SIZES, LARGEST_DROP, ROWS = 9, 4, 0.14f0, 32

function levels(outlines, letters, low, high)
    all(isfinite, low) && all(high .> low) || return fill(0.5f0, LEVEL_COLUMNS * LEVEL_SIZES)
    height = high[2] - low[2]
    ## Squares around the string, with room for the drops.
    room = LARGEST_DROP * height
    side = (height + 2room) / ROWS
    corner = low .- room
    ink = ink_map(outlines, letters, corner, side, ceil(Int, (high[1] - low[1] + 2room) / side), ROWS)
    sums = zeros(Float32, size(ink) .+ 1)
    sums[2:end, 2:end] = cumsum(cumsum(ink; dims = 1); dims = 2)
    found = Matrix{Float32}(undef, LEVEL_SIZES, LEVEL_COLUMNS)
    part = (high[1] - low[1]) / (LEVEL_COLUMNS - 1) / side
    for k in 1:LEVEL_SIZES
        near = surroundings(sums, k / LEVEL_SIZES * room / side)
        for column in 1:LEVEL_COLUMNS
            middle = room / side + (column - 1) * part
            columns = max(1, floor(Int, middle - part)):min(size(ink, 1), ceil(Int, middle + part))
            filled = clamp(round(Int, sum(view(ink, columns, :))), 1, length(columns) * size(ink, 2))
            found[k, column] = clamp(partialsort!(vec(near[columns, :]), filled; rev = true), 0.02f0, 0.5f0)
        end
    end
    return vec(found)
end

# Which share of each square is ink, for `across` × `up` squares from `corner` on.
function ink_map(outlines, letters, corner, side, across, up)
    ## How the share changes from one square to the next one on the right.
    changes = zeros(Float32, across + 1, up)
    lines = 4
    for letter in Iterators.partition(letters, 5)
        from, size, place = Vec2f(letter[1], letter[2]), Vec2f(letter[3], letter[4]), Int(letter[5])
        minimum(size) > 0 || continue
        count = Int(outlines[place + 1])
        for k in 0:(count - 1)
            at = place + FIRST_PIECE + 6k
            ## An outline counts y from the top.
            a, c, b = ((from + Vec2f(outlines[at + 2j + 1], 1 - outlines[at + 2j + 2]) .* size - corner) / side .* Vec2f(1, lines) for j in 0:2)
            for line in max(1, ceil(Int, min(a[2], b[2]) + 0.5f0)):min(lines * up, ceil(Int, max(a[2], b[2]) - 0.5f0))
                x = clamp(x_at(a, c, b, line - 0.5f0), 0, across - 0.001f0)
                square, rest = floor(Int, x), x % 1
                change = sign(b[2] - a[2]) / lines
                changes[square + 1, cld(line, lines)] += change * (1 - rest)
                changes[square + 2, cld(line, lines)] += change * rest
            end
        end
    end
    return clamp.(abs.(cumsum(changes; dims = 1)[1:across, :]), 0, 1)
end
# Where a parabola that goes only up or only down reaches the height `y`.
function x_at(a, c, b, y)
    k, h = a[2] - 2c[2] + b[2], c[2] - a[2]
    root = sqrt(max(h^2 - k * (a[2] - y), 0))
    q = h + (b[2] > a[2] ? root : -root)
    t = q == 0 ? 0.0f0 : clamp((y - a[2]) / q, 0, 1)
    return (1 - t)^2 * a[1] + 2t * (1 - t) * c[1] + t^2 * b[1]
end

# Which share of the surroundings of each square is ink, for drops that are `round` squares large. `sums` has the ink of all
# squares to the left of and below each corner. One rectangle takes the place of the nine in `melting.wgsl`: with SPREAD, it
# spreads the ink as far as they do.
const SPREAD = 1.62f0
function surroundings(sums, round)
    across, up = size(sums) .- 1
    half = SPREAD * round / 2
    ## The ink up to each edge of the rectangles: first between two columns, then between two rows.
    columns = [between(sums, clamp(i - 0.5f0 + side * half, 0, across), j) for i in 1:across, j in 1:(up + 1), side in (-1, 1)]
    strips = columns[:, :, 2] .- columns[:, :, 1]
    up_to(i, y) = (k = min(floor(Int, y), up - 1); (1 - y + k) * strips[i, k + 1] + (y - k) * strips[i, k + 2])
    return [(up_to(i, clamp(j - 0.5f0 + half, 0, up)) - up_to(i, clamp(j - 0.5f0 - half, 0, up))) / (2half)^2 for i in 1:across, j in 1:up]
end
function between(sums, x, j)
    i = min(floor(Int, x), size(sums, 1) - 2)
    return (1 - x + i) * sums[i + 1, j] + (x - i) * sums[i + 2, j]
end

# ### Triangles

function add_computations!(scene, @nospecialize(plot::Union{Heatmap, Image}), attr)
    haskey(attr, :model_f32c) || Makie.register_model_f32c!(attr)
    plot isa Heatmap && add_cells!(attr)
    return _ensure_clip_planes!(attr)
end
function add_computations!(scene, @nospecialize(plot::Makie.Surface), attr)
    haskey(attr, :positions_transformed_f32c) || Makie.add_computation!(attr, Val(:surface_as_mesh))
    haskey(attr, :pattern_uv_transform) || Makie.add_computation!(attr, scene, Val(:pattern_uv_transform))
    return _ensure_clip_planes!(attr)
end
function add_computations!(scene, @nospecialize(plot::MeshScatter), attr)
    haskey(attr, :f32c_scale) || Makie.add_computation!(attr, scene, Val(:meshscatter_f32c_scale))
    return _ensure_clip_planes!(attr)
end

function in_light(attr)
    names = (:diffuse, :specular, :shininess, :backlight)
    return Attribute["shading" => attr[:use_shading][]; [string(name) => attr[name][] for name in names]]
end
uv_transform_4x4(m) = Makie.Mat4f(m[1:3, 1]..., 0, m[1:3, 2]..., 0, m[1:3, 3]..., 0, 0, 0, 0, 1)

function triangles_between(attr, positions, faces, uvs, uv_transform, changes, interpolate)
    attributes = Attribute[
        "position" => Many{Float32}(positions, min(3, length(eltype(positions))), changes),
        "faces" => Many{UInt32}(triangles(faces), 3, changes),
        "uv_transform" => uv_transform_4x4(uv_transform),
        "interpolate" => interpolate,
    ]
    isnothing(uvs) || push!(attributes, "uv" => Many{Float32}(uvs, 2, changes))
    return "triangles", append!(attributes, plot_colors(attr))
end

function plot_attributes(description, scene, @nospecialize(plot::Union{Heatmap, Image}), attr)
    positions, faces, uvs, uv_transform = picture_mesh(scene, plot, attr)
    changes = version(attr, plot isa Heatmap ? :cell_corners : :positions_transformed_f32c)
    return triangles_between(attr, positions, faces, uvs, uv_transform, changes, Bool(value_or(attr, :interpolate, false)))
end
function plot_attributes(description, scene, @nospecialize(plot::Makie.Mesh), attr)
    uv_transform = haskey(attr, :pattern_uv_transform) ? _to_mat3(attr[:pattern_uv_transform][]) : Makie.Mat3f(Makie.I)
    kind, attributes = triangles_between(attr, attr[:positions_transformed_f32c][], attr[:faces][], value_or(attr, :texturecoordinates, nothing), uv_transform,
        version(attr, :positions_transformed_f32c, :faces), Bool(value_or(attr, :interpolate, false)))
    return kind, append!(attributes, normals(attr, :normals), in_light(attr))
end
function plot_attributes(description, scene, @nospecialize(plot::Makie.Surface), attr)
    uv_transform = _to_mat3(attr[:pattern_uv_transform][])
    if !attr[:fetch_pixel][]
        ## The first and the last values lie at the edges of the surface.
        count = size(attr[:z][])
        uv_transform *= Makie.uv_transform(Vec2f(0.5 ./ count), Vec2f((count .- 1) ./ count))
    end
    kind, attributes = triangles_between(attr, attr[:positions_transformed_f32c][], attr[:faces][], attr[:texturecoordinates][], uv_transform,
        version(attr, :positions_transformed_f32c, :faces), Bool(value_or(attr, :interpolate, true)))
    return kind, append!(attributes, normals(attr, :normals), in_light(attr))
end

function normals(attr, name)
    values = value_or(attr, name, nothing)
    return isnothing(values) ? Attribute[] : Attribute["normal" => Many{Float32}(values, 3, version(attr, name))]
end

function plot_attributes(description, scene, @nospecialize(plot::MeshScatter), attr)
    turned = attr[rotation_name(attr)][]
    low, high, is_ball = box_and_ball(attr[:vertex_position][], attr[:faces][], value_or(attr, :normal, nothing))
    attributes = Attribute[
        "position" => each(attr, :positions_transformed_f32c, 3),
        "size" => each(attr, :markersize, 3),
        "rotation" => turned isa Number ? Makie.to_rotation(Float32(turned)) : each(attr, rotation_name(attr), 4),
        "scale" => Vec3f(attr[:f32c_scale][]),
        "transform_marker" => attr[:transform_marker][],
        "corner" => Many{Float32}(attr[:vertex_position][], 3, version(attr, :vertex_position)),
        "faces" => Many{UInt32}(triangles(attr[:faces][]), 3, version(attr, :faces)),
        "low" => low,
        "high" => high,
        "ball" => is_ball ? usual_ball(attr, (high[1] - low[1]) / 2) : Vec4f(0),
        "uv_transform" => uv_transform_4x4(_to_mat3(attr[:pattern_uv_transform][])),
        "interpolate" => value_or(attr, :interpolate, false),
    ]
    uvs = attr[:uv][]
    isnothing(uvs) || push!(attributes, "uv" => Many{Float32}(uvs, 2, version(attr, :uv)))
    append!(attributes, normals(attr, :normal), in_light(attr), plot_colors(attr))
    return "meshes", push!(attributes, "faintest" => faintest(Dict(attributes)))
end

# The box around a mesh, and whether the mesh is a whole sphere, such as Makie's `Sphere`: all its points and normals are those of a sphere, and its
# triangles enclose nearly as much. The box is that of the sphere then, whose sides the points don't have to reach.
function box_and_ball(points, faces, normals)
    low, high = reduce((a, b) -> min.(a, b), points; init = Vec3f(Inf32)), reduce((a, b) -> max.(a, b), points; init = Vec3f(-Inf32))
    (isnothing(normals) || isempty(points)) && return low, high, false
    radius = maximum(high .- low) / 2
    center = Vec3f(first(points)) - radius * normalize(first(normals))
    all(((point, normal),) -> norm(Vec3f(point) - center - radius * normalize(normal)) <= 1.0f-3 * radius, zip(points, normals)) || return low, high, false
    volume = sum(((a, b, c),) -> dot(points[a] - center, cross(points[b] - center, points[c] - center)) / 6, faces; init = 0.0f0)
    abs(volume) >= 0.95f0 * 4 * Float32(pi) / 3 * radius^3 || return low, high, false
    return center .- radius, center .+ radius, true
end

# The middle of the places of a plot, and the usual radius there of a sphere that has this `radius` in the mesh. A thousand places are enough for it.
function usual_ball(attr, radius)
    places, sizes = attr[:positions_transformed_f32c][], attr[:markersize][]
    chosen = filter(i -> all(isfinite, places[i]), eachindex(places)[1:max(1, length(places) ÷ 1000):end])
    isempty(chosen) && return Vec4f(0)
    longest = sum(i -> maximum(abs, Makie.sv_getindex(sizes, i)), chosen) / length(chosen)
    return Vec4f((sum(i -> Makie.to_ndim(Point3f, places[i], 0), chosen) ./ length(chosen))..., radius * longest * maximum(abs, attr[:f32c_scale][]))
end

# ### Volumes and voxels

function box(attr, values)
    sides = (attr[:x][], attr[:y][], attr[:z][])
    return Attribute["low" => Vec3f(first.(sides)), "high" => Vec3f(last.(sides)), "counts" => Vec3f(size(values))]
end

function plot_attributes(description, scene, @nospecialize(plot::Makie.Volume), attr)
    values = attr[:volume][]
    isempty(values) && return nothing, Attribute[]
    attributes = append!(box(attr, values), in_light(attr))
    push!(attributes, "color" => colors(attr, :volume, values), "algorithm" => Int(attr[:algorithm][]), "interpolate" => attr[:interpolate][])
    foreach(name -> push!(attributes, string(name) => attr[name][]), (:samples, :absorption, :isovalue, :isorange))
    return "volume", eltype(values) <: Real ? append!(attributes, colormap(attr)) : attributes
end

function plot_attributes(description, scene, @nospecialize(plot::Makie.Voxels), attr)
    chunk = attr[:chunk_u8][]
    isempty(chunk) && return nothing, Attribute[]
    colored = haskey(attr, :voxel_color) ? :voxel_color : :voxel_colormap
    attributes = append!(box(attr, chunk), in_light(attr))
    push!(attributes, "cells" => Many{UInt8}(four_by_four(chunk), 4, version(attr, :chunk_u8)), "gap" => attr[:gap][])
    append!(attributes, voxel_colors(attr, scene, colored, attr[colored][]))
    return "voxels", attributes
end
# A color for each number.
voxel_colors(attr, scene, name, colors::AbstractVector) = Attribute["colormap" => Many{UInt8}(voxel_palette(i -> rgbaf(colors[i]), length(colors)), 4, version(attr, name))]
# A picture, of which each side of a voxel shows a part. Without parts, each side shows the whole picture.
function voxel_colors(attr, scene, name, picture::AbstractMatrix)
    haskey(attr, :packed_uv_transform) || Makie.add_computation!(attr, scene, Val(:voxel_uv_transform))
    parts, versions = sides_of(attr[:packed_uv_transform][]), version(attr, :packed_uv_transform)
    return Attribute[
        "color" => colors(attr, name, picture),
        "interpolate" => attr[:interpolate][],
        "sides" => Many{Float32}(parts, 2, versions),
        "colormap" => Many{UInt8}(voxel_palette(_ -> RGBAf(1, 1, 1, 1), length(parts) ÷ 18), 4, versions),
    ]
end
# The colors of the numbers from 0 to 255. Number 0 is empty, and so are those after `count`.
voxel_palette(color, count) = [i in 1:count ? color(i) : RGBAf(0, 0, 0, 0) for i in 0:255]
# Three vectors for each of six sides of each number, which `voxels.wgsl` explains. Makie has them once for all sides, or for each side.
sides_of(::Nothing) = repeat([Vec2f(1, 0), Vec2f(0, 1), Vec2f(0, 0)], 6 * 255)
sides_of(parts::AbstractMatrix) = vec(repeat(reshape(parts, 3, 1, :), 1, 6, 1))
sides_of(parts::AbstractArray{<:Any, 3}) = vec(permutedims(parts, (1, 3, 2)))
# The numbers of the voxels, four in each value.
four_by_four(chunk) = reinterpret(RGBA{N0f8}, [vec(chunk); zeros(UInt8, mod(-length(chunk), 4))])

# ## Outlines

all_outlines(description) = Many{Float32}(description.outlines.values, 1, UInt64(length(description.outlines.values)))

# Where the outline of each letter or marker of the plot begins in the outlines of the figure, to which new ones are added.
function outlines!(outlines::Outlines, attr, markers_name, fonts_name)
    markers, atlas, fonts = attr[markers_name][], attr[:atlas][], attr[fonts_name][]
    markers isa AbstractVector || return Float32(outline!(outlines, atlas, markers, Makie.sv_getindex(fonts, 1)))
    places = [UInt32(outline!(outlines, atlas, marker, Makie.sv_getindex(fonts, i))) for (i, marker) in enumerate(markers)]
    return Many{UInt32}(places, 1, version(attr, markers_name, fonts_name))
end
function outline!(outlines::Outlines, atlas, marker, font)
    hash, marker, font = Makie.get_marker_hash(atlas, marker, font)
    return get!(outlines.places, hash) do
        place = length(outlines.values)
        append!(outlines.values, outline_values(outline_pieces(_atlas_outline(atlas, marker, font))))
        return place
    end
end

# The corners of the triangles that fill the shape of a marker, three for each, or nothing if the shape has round sides, several parts or many corners.
# The third number tells which sides of the triangle lie inside of the shape, where another triangle goes on: 1 for the side across from its first corner, 2 and 4
# for the others.
# Most of Makie's markers have only straight sides. The graphics card fills triangles much faster than a shader finds what a curve encloses.
#
# Each triangle knows only its own sides, so beside a flat angle, pixels that belong to one triangle miss the edge of the next one. A marker with an angle
# below `SMALLEST_ANGLE` in degrees is drawn from its outline. All markers of Makie have larger ones.
const MOST_CORNERS, SMALLEST_ANGLE = 32, 20
function triangles_of(atlas, marker, font)
    _, marker, font = Makie.get_marker_hash(atlas, marker, font)
    pieces = outline_pieces(_atlas_outline(atlas, marker, font))
    count = length(pieces)
    3 <= count <= MOST_CORNERS && all(((a, control, b),) -> control == (a + b) / 2, pieces) || return Vec3f[]
    all(i -> pieces[i][3] == pieces[mod1(i + 1, count)][1], 1:count) || return Vec3f[]
    corners = [Point2f(first(piece)) for piece in pieces]
    faces = [convert.(Int, Tuple(face)) for face in Makie.GeometryBasics.earcut_triangulate([corners])]
    angle(a, b, c) = (u = corners[b] - corners[a]; v = corners[c] - corners[a]; atand(abs(u[1] * v[2] - u[2] * v[1]), sum(u .* v)))
    all(((a, b, c),) -> min(angle(a, b, c), angle(b, c, a), angle(c, a, b)) >= SMALLEST_ANGLE, faces) || return Vec3f[]
    return mapreduce(vcat, faces; init = Vec3f[]) do (a, b, c)
        inside = sum(((k, (i, j)),) -> mod(i - j, count) in (1, count - 1) ? 0 : 2^(k - 1), enumerate(((b, c), (c, a), (a, b))))
        return [Vec3f(corners[i]..., inside) for i in (a, b, c)]
    end
end

# ### Curves as parabolas
#
# A font describes a letter by lines and by curves with two control points. The shader takes parabolas that go only up or
# only down, because each of those crosses a height once:
#
#          ___                             __ | __
#         /   \          cut at the       /   |   \      two parabolas or more
#        |     |        highest point    |    |    |     for each side

# A parabola: its start, its control point and its end.
const Piece = NTuple{3, Vec2f}

# The pieces of an outline that `_atlas_outline` describes. Each contour ends where it began.
function outline_pieces(segments)
    pieces = Piece[]
    here = start = Vec2f(0)
    for segment in segments
        kind = segment["kind"]
        if kind == "close"
            line!(pieces, here, start)
            here = start
            continue
        end
        to = Vec2f(segment["to"])
        if kind == "move"
            line!(pieces, here, start)
            start = to
        elseif kind == "line"
            line!(pieces, here, to)
        elseif kind == "quad"
            control = Vec2f(segment["control"])
            curve!(pieces, here, here + (control - here) * 2 / 3, to + (control - to) * 2 / 3, to)
        else
            curve!(pieces, here, Vec2f(segment["control1"]), Vec2f(segment["control2"]), to)
        end
        here = to
    end
    line!(pieces, here, start)
    return pieces
end

line!(pieces, a, b) = piece!(pieces, a, (a + b) / 2, b)
function piece!(pieces, a, control, b)
    a == b || push!(pieces, (a, Vec2f(control[1], clamp(control[2], minmax(a[2], b[2])...)), b))
    return
end

# Cut a curve with two control points where it turns between up and down, and each part into parabolas.
function curve!(pieces, a::Vec2f, c::Vec2f, d::Vec2f, b::Vec2f)
    a == c && d == b && return line!(pieces, a, b)
    at(t) = (1 - t)^3 * a + 3(1 - t)^2 * t * c + 3(1 - t) * t^2 * d + t^3 * b
    slope(t) = 3(1 - t)^2 * (c - a) + 6(1 - t) * t * (d - c) + 3t^2 * (b - d)
    ## The slope in y is `u t^2 + 2 v t + w`, without the factor 3.
    w = c[2] - a[2]
    v = d[2] - c[2] - w
    u = b[2] - d[2] - (d[2] - c[2]) - v
    turns = if abs(u) < 1.0f-7
        v == 0 ? () : (-w / 2v,)
    elseif v^2 > u * w
        minmax((-v - sqrt(v^2 - u * w)) / u, (-v + sqrt(v^2 - u * w)) / u)
    else
        ()
    end
    start = 0.0f0
    for stop in (turns..., 1.0f0)
        start < stop <= 1 || continue
        parts = stop - start > 0.6f0 ? 3 : 2
        step = (stop - start) / parts
        for i in 1:parts
            s, t = start + (i - 1) * step, i == parts ? stop : start + i * step
            piece!(pieces, at(s), (at(s) + at(t)) / 2 + step / 4 * (slope(s) - slope(t)), at(t))
        end
        start = stop
    end
    return
end

# The numbers of an outline as `curves.wgsl` explains them: how many pieces it has, the box around it, where the pieces of each band are, all pieces, and
# then where the pieces of each band are. A flat piece covers nothing, so the bands leave it out.
const BANDS = Tuple((band, bands) for bands in (1, 2, 4, 8, 16) for band in 1:bands)
const FIRST_PIECE = 5 + 2length(BANDS)
function outline_values(pieces)
    low, high = reduce((a, b) -> min.(a, b), Iterators.flatten(pieces); init = Vec2f(Inf)), reduce((a, b) -> max.(a, b), Iterators.flatten(pieces); init = Vec2f(-Inf))
    values = isempty(pieces) ? zeros(Float32, 5) : Float32[length(pieces), low..., high...]
    lists = Float32[]
    for (band, bands) in BANDS
        near = findall(((a, _, b),) -> a[2] != b[2] && max(a[2], b[2]) >= (band - 1.5f0) / bands && min(a[2], b[2]) <= (band + 0.5f0) / bands, pieces)
        push!(values, FIRST_PIECE + 6length(pieces) + length(lists), length(near))
        append!(lists, FIRST_PIECE .+ 6 .* (near .- 1))
    end
    foreach(piece -> foreach(point -> append!(values, point), piece), pieces)
    return append!(values, lists)
end

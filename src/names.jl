# # Names of the parts of a figure
#
# A part of a figure, a scene or a plot, has a *name*: a path that says which part it is. When a figure turns into another
# one, parts with the same name are the same thing, so it moves and changes. A part whose name only one of them has
# appears or disappears.
#
#     axis 1                        a block, by its type and its place among the blocks of that type
#     axis 1/x axis/ticklabels      a part of the block, as Makie calls it
#     axis 1/plots/2                the second plot of the axis
#     legend 1/entry odd/marker     a part of the entry of a legend with the label "odd"
#
# A package that builds figures knows better what a block or a plot is, and adds methods of `part_name` and `part_change`.

"""
    part_name(part) -> Union{String, Nothing}

The name of a block or a plot of a figure among the parts around it, for example `"fit"` for the line of a fit. With
`nothing`, the part gets its name from its type and its place.
"""
part_name(part) = nothing

"""
    part_change(part) -> Union{Symbol, Nothing}

How a block or a plot of a figure appears and disappears, and how it turns into the part with its name in the next figure if
the two can't be mixed, such as two lines of which one is dashed:

- `:fade`: it becomes transparent.
- `:shrink`: a line gets thin, a marker or a text gets small, and a tick gets short. A mesh, a band and an image fade.
- `:melt`: a text melts and becomes solid again as the other one. Without another one, it is written. All else fades.
- `:write`: a pen draws the outlines of a text, which then fill. All else fades.

A block decides for all its plots, and a plot for the plots that it consists of. With `nothing`, ticks shrink, their labels
fade, other texts melt, and all else fades.
"""
part_change(part) = nothing

const Changes = Dict{UInt64, Symbol}

"What `part_change` says about the plots of `figure`, by their `objectid`."
function part_changes(figure::Makie.Figure)
    changes = Changes()
    change_scene!(changes, Makie.get_scene(figure), nothing)
    for block in figure.content
        block isa Makie.Block || continue
        change = part_change(block)
        isnothing(change) && continue
        change_scene!(changes, block.blockscene, change)
    end
    return changes
end
function change_scene!(changes::Changes, scene::Scene, change)
    foreach(plot -> change_plot!(changes, plot, change), scene.plots)
    foreach(child -> change_scene!(changes, child, change), scene.children)
    return
end
function change_plot!(changes::Changes, @nospecialize(plot), change)
    change = something(part_change(plot), Some(change))
    isnothing(change) || (changes[UInt64(objectid(plot))] = change)
    foreach(child -> change_plot!(changes, child, change), plot.plots)
    return
end

const Names = Dict{UInt64, String}

"The names of all scenes and plots of `figure`, by their `objectid`."
part_names(figure::Makie.Figure) = part_names(figure, Makie.get_scene(figure))
function part_names(figure::Makie.Figure, root::Scene)
    names = part_names(root)
    types, counts = Dict{String, Int}(), Dict{String, Int}()
    for block in figure.content
        block isa Makie.Block || continue
        type = lowercase(string(nameof(typeof(block))))
        number = types[type] = get(types, type, 0) + 1
        name_parts!(names, block, once!(counts, something(part_name(block), "$type $number")))
    end
    return names
end
function part_names(scene::Scene)
    names = Names()
    name_scene!(names, scene, "figure")
    return names
end

name!(names::Names, part, name) = names[UInt64(objectid(part))] = name

# A scene and all in it, by the place of each. Later calls give better names to the parts that they know.
function name_scene!(names::Names, scene::Scene, name)
    name!(names, scene, name)
    name_plots!(names, scene.plots, name)
    foreach(((i, child),) -> name_scene!(names, child, "$name/scene $i"), enumerate(scene.children))
    return
end
function name_plots!(names::Names, plots, name)
    counts = Dict{String, Int}()
    foreach(((i, plot),) -> name_plot!(names, plot, "$name/$(once!(counts, something(part_name(plot), string(i))))"), enumerate(plots))
    return
end
# `name`, or `name (2)` for the second part around that has it. `counts` holds how often each name came.
function once!(counts, name)
    number = counts[name] = get(counts, name, 0) + 1
    return number == 1 ? name : "$name ($number)"
end
function name_plot!(names::Names, @nospecialize(plot), name)
    name!(names, plot, name)
    foreach(((i, child),) -> name_plot!(names, child, "$name/$i"), enumerate(plot.plots))
    return
end

name_parts!(names::Names, block, name) = name_scene!(names, block.blockscene, name)
function name_parts!(names::Names, axis::Axis, name)
    name_scene!(names, axis.blockscene, name)
    for (part, plot) in axis.elements
        plot isa Plot && name_plot!(names, plot, "$name/$part")
    end
    name_axis_line!(names, axis.xaxis, "$name/x axis")
    name_axis_line!(names, axis.yaxis, "$name/y axis")
    name!(names, axis.scene, "$name/plots")
    name_plots!(names, axis.scene.plots, "$name/plots")
    return
end
function name_parts!(names::Names, colorbar::Colorbar, name)
    name_scene!(names, colorbar.blockscene, name)
    name_axis_line!(names, colorbar.axis, "$name/axis")
    return
end
function name_axis_line!(names::Names, line::Makie.LineAxis, name)
    foreach(((part, plot),) -> plot isa Plot && name_plot!(names, plot, "$name/$part"), line.elements)
    return
end

# An entry of a legend has the name of its label, so it stays the same entry when another one comes before it. The scene of
# the legend has a plot for each element of an entry, in the order of the entries, and a scene for each title and each label:
#
#     group     legend 1/title 1
#     ● even    legend 1/entry even/marker     legend 1/entry even/label
#     ● odd     legend 1/entry odd/marker      legend 1/entry odd/label
function name_parts!(names::Names, legend::Legend, name)
    name_scene!(names, legend.blockscene, name)
    counts = Dict{String, Int}()
    markers, texts = String[], String[]
    for (i, (title, entries)) in enumerate(legend.entrygroups[])
        isnothing(title) || push!(texts, "$name/title $i")
        for entry in entries
            ## Makie draws nothing for an entry without a label.
            isnothing(entry.label[]) && continue
            part = once!(counts, "$name/entry $(label_text(entry.label[]))")
            append!(markers, "$part/marker$(k == 1 ? "" : " $k")" for k in eachindex(entry.elements))
            push!(texts, "$part/label")
        end
    end
    ## The first plot is the box around the legend.
    plots = legend.scene.plots[2:end]
    labels = filter(child -> !isempty(child.plots) && first(child.plots) isa Makie.Text, legend.scene.children)
    length(plots) == length(markers) && foreach((plot, part) -> name_plot!(names, plot, part), plots, markers)
    length(labels) == length(texts) && foreach((label, part) -> name_scene!(names, label, part), labels, texts)
    return
end
label_text(label) = string(label)
label_text(label::Makie.RichText) = String(label)

# ## Ticks
#
# A tick, its label and its grid line stand for a value of the axis. When the limits change, each of them stays at its value,
# so the viewer needs to know the values, and where a value lies on the axis:
#
#                from                                    to
#     across ─────┼────────┬────────┬────────┬───────────┼─────
#                lo        2        4        6           hi

# The axis line that each plot of `figure` belongs to, by the `objectid` of the plot.
function plots_with_ticks(figure::Makie.Figure)
    lines = Dict{UInt64, Makie.LineAxis}()
    for block in figure.content
        add_ticks!(lines, block)
    end
    return lines
end
add_ticks!(lines, block) = nothing
add_ticks!(lines, colorbar::Colorbar) = add_ticks!(lines, colorbar.axis)
function add_ticks!(lines, line::Makie.LineAxis)
    for part in (:ticklines, :minorticklines, :ticklabels)
        haskey(line.elements, part) && (lines[UInt64(objectid(line.elements[part]))] = line)
    end
    return
end
function add_ticks!(lines, axis::Axis)
    for (letter, line) in ((:x, axis.xaxis), (:y, axis.yaxis))
        add_ticks!(lines, line)
        for part in (:gridlines, :minorgridlines)
            lines[UInt64(objectid(axis.elements[Symbol(letter, part)]))] = line
        end
    end
    return
end

# What the viewer gets about a plot of ticks. `limits` are the scaled values at both ends of the axis, `place` is where
# these ends are, and `across` where each piece starts and ends in the other direction, all in units of the figure.
# `scale` is a number that two axes share if they have the same scale. For each tick, `values` has its scaled value,
# `counts` how many points or letters it has, and `keys` a number that changes with its letters.
struct Ticks
    limits::NTuple{2, Float64}
    place::NTuple{2, Float64}
    across::NTuple{2, Float64}
    vertical::Bool
    scale::UInt32
    values::Vector{Float64}
    counts::Vector{UInt32}
    keys::Vector{UInt32}
end

# The ticks of `plot` from the places of its points. `counts` and `keys` are as above.
function ticks_of(line::Makie.LineAxis, points::AbstractVector, starts, ends, counts, keys)
    attributes = line.attributes
    a, b = attributes.endpoints[]
    vertical = a[1] == b[1]
    d = vertical ? 2 : 1
    place = Float64.((a[d], b[d]))
    attributes.reversed[] && (place = reverse(place))
    scale = haskey(attributes, :scale) ? attributes.scale[] : identity
    limits = Float64.(scale.(Tuple(attributes.limits[])))
    isempty(starts) && return nothing
    values = [limits[1] + (points[i][d] - place[1]) / (place[2] - place[1]) * (limits[2] - limits[1]) for i in starts]
    across = Float64.((points[first(starts)][3 - d], points[first(ends)][3 - d]))
    return Ticks(limits, place, across, vertical, short_hash(string(scale)), values, counts, keys)
end
ticks_of(line, @nospecialize(plot)) = nothing
function ticks_of(line::Makie.LineAxis, plot::LineSegments)
    points = plot.attributes[:positions_transformed_f32c][]
    count = length(points) ÷ 2
    return ticks_of(line, points, 1:2:2count, 2:2:2count, fill(UInt32(2), count), zeros(UInt32, count))
end
function ticks_of(line::Makie.LineAxis, plot::Makie.Text)
    attr = plot.attributes
    blocks = filter(!isempty, attr[:text_blocks][])
    letters = attr[:glyphindices][]
    keys = [short_hash(letters[block]) for block in blocks]
    return ticks_of(line, attr[:per_char_positions_transformed_f32c][], first.(blocks), first.(blocks), UInt32.(length.(blocks)), keys)
end

# How a plot changes if nobody chose, where `line` is its axis if it shows ticks.
usual_change(line, @nospecialize(plot)) = :fade
usual_change(::Nothing, @nospecialize(plot::Makie.Text)) = :melt
usual_change(line::Makie.LineAxis, @nospecialize(plot::LineSegments)) =
    any(==(plot), (line.elements[:ticklines], line.elements[:minorticklines])) ? :shrink : :fade

short_hash(value) = (hash(value) >> 32) % UInt32

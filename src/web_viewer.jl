# # The viewer of saved figures
#
# `save` writes a viewer that can draw the figures of a webpage, and nothing else. The full one has shaders and functions for everything that WgpuMakie draws, and most figures need less than
# half of that:
#
#     save("lines.html", …; folder = "figures")   ──▶ figures/viewer.js with the parts lines, shapes
#     save("brain.html", …; folder = "figures")   ──▶ figures/viewer.js with the parts lines, shapes, volume, order, moments
#
# So each `save` into a folder adds the parts that its figure needs, and the figures before it still work. `src/viewer/parts.jl` says which parts there are.
#
# The first line of `viewer.js` is a comment with its figures and its parts. Parts never go away again: to get rid of them, save the figures into a new folder.

# What a viewer is for: the paths of its figures, seen from its folder, and the names of its parts.
struct ViewerContents
    figures::Vector{String}
    parts::Vector{String}
end
const NOTHING_YET = ViewerContents([], [])
Base.union(one::ViewerContents, other::ViewerContents) = ViewerContents(sort!(union(one.figures, other.figures)), sort!(union(one.parts, other.parts)))
function viewer_contents(file)
    isfile(file) || return NOTHING_YET
    line = match(r"^// (\{.*\})$", readline(file))
    isnothing(line) && return NOTHING_YET
    (; figures, parts) = JSON.parse(line[1])
    return ViewerContents(figures, parts)
end

# ## Which parts
#
# The core on the desktop reads the figure and says which parts of the core it needs. The functions of Makie for the cameras are parts too: see `gen/core/makie.jl`.
#
# With `can_change`, JavaScript of another webpage can change the plots. So the core also reads what it could do: show all hidden plots, and give those of the user a color that something
# shows through.
function parts_of(description::Description, messages, scene::Scene, figure; can_change)
    bits = can_change ? Desktop.parts(description.new_arrays, messages, possible_changes(description, scene, figure)) : Desktop.parts(description.new_arrays, messages)
    parts = [part.name for (i, part) in enumerate(web_parts("saved").parts) if bits >> (i - 1) & 1 == 1]
    foreach(part -> part.visible[] && append!(parts, parts_of_camera(part, Makie.cameracontrols(part))), all_scenes(scene))
    ## A plot without points gets them from JavaScript, and nobody knows how many.
    can_change && any(is_waiting, plots_of_user(scene, figure)) && push!(parts, "large")
    ## With `gbaa`, lines and markers save their edges once JavaScript gives them a color that nothing shows through.
    can_change && description.gbaa && push!(parts, "smoothing")
    return sort!(unique!(parts))
end
function possible_changes(description, scene, figure)
    batch = Batch()
    of_user = Set(UInt64(objectid(plot)) for plot in simple_plots(plots_of_user(scene, figure)))
    for (id, plot) in description.plots
        plot.shows || continue
        message = open_message!(batch, "change_plot")
        field!(batch, "number", plot.number)
        field!(batch, "visible", true)
        id in of_user && field!(batch, "opaque", false)
        close!(batch, message)
    end
    return Vector(frame(batch))
end
function is_waiting(plot)
    isempty(plot.plots) || return all(is_waiting, plot.plots)
    return plot isa Union{Lines, LineSegments, Scatter, MeshScatter} && isempty(plot.positions[])
end
# Most texts have no lines, for which Makie still adds a plot.
is_waiting(plot::Makie.Text) = false
# The plots of the figure without those that Makie adds, such as the ticks of an `Axis`.
plots_of_user(scene, figure::Nothing) = reduce(vcat, (part.plots for part in all_scenes(scene)); init = Plot[])
plots_of_user(scene, figure) = reduce(vcat, (block.scene.plots for block in figure.content if hasproperty(block, :scene)); init = scene.plots)
# The plots that others consist of.
simple_plots(plots) = reduce(vcat, (isempty(plot.plots) ? [plot] : simple_plots(plot.plots) for plot in plots); init = Plot[])

parts_of_camera(scene, camera) = String[]
# The user zooms a flat scene with a rectangle, which is hidden until then: see `add_rectangle!`. Makie's `cam2d!` has a hidden one too, of lines.
const RECTANGLE_PARTS = ["triangles", "transparency", "lines"]
parts_of_camera(scene, camera::Makie.Camera2D) = ["camera_numbers", "camera_flat", "translate_flat", "zoom_flat", RECTANGLE_PARTS...]
parts_of_camera(scene, camera::Makie.Camera3D) = ["camera_numbers", camera_name(camera), replace(camera_name(camera), "camera" => "center"), "rotate", "translate", "zoom", "unit"]

# The list of `gen/core/parts.jl` for one of the two WebAssembly files.
web_parts(name) = JSON.parsefile(joinpath(web_viewer_folder(), "$name.json"))

# ## The script

# One script with the core of the viewer and the functions of Makie. Its files share their names, so each loses its imports and exports. It also has no comments and
# no indentation, because each reader of the webpage downloads it.
function viewer_script(contents::ViewerContents)
    folder = web_viewer_folder()
    all(isfile, joinpath.(folder, ["host.js", "core.js", "gestures.js", "control.js", "figures.js", "saved.wasm", "saved.json", "makie.wasm", "makie.json"])) ||
        error("The web viewer in $folder is not complete. Build it with `julia --project=gen/core gen/core/build.jl web` in $(pkgdir(@__MODULE__)).")
    code(file) = replace(read(joinpath(folder, file), String), COMMENT => "", r"^import .*\n"m => "", r"^export "m => "", r"^ +"m => "")
    bits = sum(UInt32(1) << (i - 1) for (i, part) in enumerate(web_parts("saved").parts) if part.name in contents.parts; init = UInt32(0))
    return join(["// $(JSON.json(contents))"; code.(["host.js", "core.js", ("camera_numbers" in contents.parts ? ["gestures.js", "control.js"] : [])..., "figures.js"]); "const PARTS = $(JSON.json(contents.parts)), PART_BITS = $bits";
        "const CORE = '$(web_program("saved", contents.parts))'"; "const MAKIE = '$("camera_numbers" in contents.parts ? web_program("makie", contents.parts) : "")'"; "export { open }\n"], "\n")
end
# A comment that has its lines for itself. One behind code stays, because `//` can also be a part of a text there, such as an address.
const COMMENT = r"^ *(?://.*|/\*(?s:.*?)\*/ *)\n"m

# A WebAssembly file with only these parts, compressed and as text. 7-Zip takes longer than the usual compression, 0.2 s, and makes the file 4 % smaller.
function web_program(name, parts)
    program = keep_parts!(read(joinpath(web_viewer_folder(), "$name.wasm")), web_parts(name), parts)
    return base64encode(read(pipeline(IOBuffer(program), `$(p7zip()) a -tgzip -mx9 -si -so -bso0 -bsp0 program`)))
end

# Empty all functions and shaders that only other parts need. All else in the file stays at its place, and the empty places vanish when the file is compressed.
function keep_parts!(program::Vector{UInt8}, list, names)
    (kept, others) = (filter(part -> (part.name in names) == is_kept, list.parts) for is_kept in (true, false))
    all_of(parts, field) = reduce(vcat, (getproperty(part, field) for part in parts); init = [])
    ## What can still be called. The functions that JavaScript calls begin, and each calls others.
    needed, closed = Set{Int}(), setdiff(all_of(others, :functions), all_of(kept, :functions))
    waiting = setdiff(values(list.exports), closed)
    while !isempty(waiting)
        number = pop!(waiting)
        number in needed && continue
        push!(needed, number)
        append!(waiting, setdiff(list.functions[number + 1][3:end], closed))
    end
    for (i, (first, last)) in enumerate(list.functions)
        i - 1 in needed && continue
        ## A function without variables (0) that stops the program (0), then instructions that do nothing (1), and the end.
        place = (first + 1):(last + 1)
        program[place] .= 0x01
        program[place[1:2]] .= 0x00
        program[last + 1] = 0x0b
    end
    for (first, last) in setdiff(all_of(others, :shaders), all_of(kept, :shaders))
        program[(first + 1):(last + 1)] .= 0x00
    end
    return program
end

# ## Saving it

# Save the viewer for the figure in `file`. Returns the address from which `saved.js` imports it, a file or an address that has all the text of the script in it, and the parts of the figure.
function save_viewer(file, folder::Nothing, parts)
    script = viewer_script(ViewerContents([], parts))
    return "data:text/javascript;charset=utf-8," * replace(script, "%" => "%25", "#" => "%23", "\n" => "%0A", "\"" => "%22", "\\" => "%5C", "<" => "%3C"), parts
end
function save_viewer(file, folder, parts)
    viewer = joinpath(folder, "viewer.js")
    ## JavaScript of another webpage can ask for the limits and the data of a plot.
    parts = sort!([parts; "requests"])
    add_to_viewer(viewer, ViewerContents([address(file, folder)], parts))
    return "./" * address(viewer, dirname(file)), parts
end
function add_to_viewer(viewer, more::ViewerContents)
    contents = union(viewer_contents(viewer), more)
    ## A webpage can show the moments between any two of the figures. Something shows through a plot that appears or disappears, so its pieces need an order.
    length(contents.figures) > 1 && (contents = union(contents, ViewerContents([], ["moments", "order"])))
    write(viewer, viewer_script(contents))
    return
end

"""
    WgpuMakie.join_viewer(from, to)

Let the viewer `to`, a file `viewer.js`, also draw all figures of the viewer `from`. For a website whose figures are in several folders and share one viewer.
"""
function join_viewer(from, to)
    (; figures, parts) = viewer_contents(from)
    return add_to_viewer(to, ViewerContents([address(joinpath(dirname(from), figure), dirname(to)) for figure in figures], parts))
end

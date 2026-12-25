# # Saving a figure as a web page
#
# `save("<file name>.html", figure)` writes one file, which shows the figure in a browser without Julia:
#
#     ┌ <file name>.html ─────────────────────────────────────────────────────────────┐
#     │ picture        the figure as a PNG, which shows at once                       │
#     │ structure      its scenes and plots, and what can change in each, as JSON     │
#     │ description    the bytes of `describe!`, compressed                           │
#     │ viewer         one JavaScript file: see `viewer_script`                       │
#     │ script         `saved.js`, a short script that uses the viewer                │
#     └───────────────────────────────────────────────────────────────────────────────┘
#
# With a `folder`, what several figures share goes there. The page then loads it, so it needs a web server:
#
#     sky.html ─────┬──▶ figures/viewer.js
#     diagram.html ┤
#                  └──▶ figures/3f0c92….bin        a large array. Its name comes from its content, so two figures with the same array share the file
#
# The script draws the figure at the size of the window, and then removes the picture. In a browser without WebGPU, the picture stays. The
# reader can turn the 3D scenes of `LScene` by dragging them, and the shaders of an animation run: see `animations.jl`. Another page can
# load the same file with the viewer, and draw it in its own way: see `figures.js`.
#
# TODO: The limits of an `Axis` and the camera of an `Axis3` can't change in a page, because Makie computes their ticks and lines anew each time, in
# Julia.

function Makie.backend_show(screen::Union{Screen, JuliaScreen}, io::IO, ::MIME"text/html", scene::Scene, figure = nothing)
    figure = Makie.get_figure(something(figure, Some(scene)))
    ## A page can draw moments between two figures, for which their parts need names.
    description = Description(; transitions = true)
    @lock FIGURE_LOCK begin
        picture = IOBuffer()
        PNGFiles.save(picture, Makie.colorbuffer(screen; figure))
        messages = copy(describe!(description, scene; figure))
        page, folder = folder_of(io), screen.config.folder
        isnothing(folder) || (folder = mkpath(joinpath(page, folder)))
        arrays, files = save_arrays(description.new_arrays, page, folder)
        contents = (; size = size(scene), files, structure(description, scene, figure)...)
        write_page(io; size = size(scene), title = screen.config.title, color = scene.backgroundcolor[], picture = take!(picture),
            structure = json(contents), description = with_arrays(messages, arrays), viewer = save_viewer(page, folder))
    end
    forget!(description)
    return
end

# The folder of the file that `save` writes. Makie gives the backend only the open file, which has its path in its name.
folder_of(io::IO) = pwd()
folder_of(io::IOContext) = folder_of(io.io)
function folder_of(io::IOStream)
    path = match(r"^<file (.*)>$"s, io.name)
    return isnothing(path) ? pwd() : dirname(abspath(path[1]))
end
address(file, page) = replace(relpath(file, page), '\\' => '/')

function write_page(io::IO; size, title, color, picture, structure, description, viewer)
    width, height = size
    title = escape_html(title)
    script = read(joinpath(pkgdir(@__MODULE__), "web", "saved.js"), String)
    ## `viewer` is the address of a file, or the script itself as an address that has all its text.
    is_inside = startswith(viewer, "data:")
    is_inside || (script = replace(script, "from 'viewer'" => "from './$viewer'"))
    print(io, """
    <!doctype html>
    <html lang="en">
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width">
    <title>$title</title>
    <style>
    body { margin: 0; height: 100vh; height: 100dvh; display: grid; place-items: center; overflow: hidden; background: #$(Colors.hex(RGB(color))) }
    #figure { position: relative; width: min(100vw, 100vh * $width / $height); width: min(100vw, 100dvh * $width / $height); aspect-ratio: $width / $height }
    #figure > * { position: absolute; width: 100%; height: 100% }
    </style>
    <div id="figure"><img alt="$title" src="data:image/png;base64,$(base64encode(picture))"></div>
    <script type="application/json" id="structure">$structure</script>
    <script type="text/plain" id="description">$(compressed(description))</script>
    $(is_inside ? "<script type=\"importmap\">{ \"imports\": { \"viewer\": \"$viewer\" } }</script>\n" : "")<script type="module">
    $script</script>
    </html>
    """)
    return
end

escape_html(text) = replace(text, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")
compressed(bytes) = base64encode(transcode(GzipCompressor, bytes))

# ## The viewer

# One script with the viewer and the functions of Makie, both compressed. Its files share their names, so each loses its imports and exports.
function viewer_script()
    folder = web_viewer_folder()
    files = joinpath.(folder, ["host.js", "core.js", "figures.js", "core.wasm", "makie.wasm"])
    all(isfile, files) || error("The web viewer in $folder is not complete. Build it with `julia --project=gen/core gen/core/build.jl web` and " *
        "`julia --project=gen/makie gen/makie/build.jl` in $(pkgdir(@__MODULE__)).")
    code(path) = replace(read(path, String), r"^import .*$"m => "", r"^export "m => "")
    return join([code.(files[1:3]); "const CORE = '$(compressed(read(files[4])))'"; "const MAKIE = '$(compressed(read(files[5])))'"; "export { open }\n"], "\n")
end

# The address of the viewer for a page.
save_viewer(page, folder::Nothing) = "data:text/javascript;charset=utf-8," * replace(viewer_script(), "%" => "%25", "#" => "%23", "\n" => "%0A", "\"" => "%22", "\\" => "%5C", "<" => "%3C")
function save_viewer(page, folder)
    file = joinpath(folder, "viewer.js")
    write(file, viewer_script())
    return address(file, page)
end

# ## The arrays

# From how many bytes on an array gets a file of its own.
const LARGE_ARRAY = 16 * 1024

# Save the large arrays. Returns those that stay in the page, and the addresses of the files of the others by their numbers.
save_arrays(arrays, page, folder::Nothing) = arrays, Dict{String, String}()
function save_arrays(arrays, page, folder)
    is_large(many) = Desktop.count_bytes(many) >= LARGE_ARRAY
    files = Dict{String, String}()
    for (number, many) in arrays
        is_large(many) || continue
        bytes = array_bytes(many)
        file = joinpath(folder, bytes2hex(sha256(bytes))[1:16] * ".bin")
        isfile(file) || write(file, bytes)
        files[string(number)] = address(file, page)
    end
    return filter(((_, many),) -> !is_large(many), arrays), files
end

# ## The structure
#
# What a page can read and change in a figure, and what `figures.js` needs for it. It has the structure of the figure in Makie. This is that of a
# `scatter` in an `Axis`:
#
#     Figure                                    { "content": [{ "type": "Axis", "blockscene": 1, "scene": 2 }],
#     └ scene                                     "scene": { "area": …, "plots": [], "children": [
#       └ ax.blockscene: grid, ticks, …             { "area": …, "plots": […], "children": [
#         └ ax.scene: what the user plots             { "area": …, "plots": [{ "type": "Scatter", "visible": true, "number": 27, "plots": [],
#                                                                               "attributes": { "positions": { "name": "position", "array": 7, … },
#                                                                                               "color": { "name": "color", "value": [0, 0, 1, 1], … } } }],
#                                                       "children": [] }] }] } }
#
# A block of `content` names its scenes by their numbers, counted from 0 in the order of this text. A scene whose camera can move also has the
# place of the camera, and `camera` with what `figures.js` needs to move it. A plot that consists of others has no `number`.

all_scenes(scene::Scene) = [scene; reduce(vcat, all_scenes.(scene.children); init = Scene[])]

function structure(description::Description, root::Scene, figure)
    scenes = all_scenes(root)
    return (; scene = scene_part(description, root), content = isnothing(figure) ? [] : [block_part(block, scenes) for block in figure.content])
end
function block_part(block, scenes)
    number(name) = findfirst(scene -> scene === getproperty(block, name), scenes) - 1
    names = filter(name -> hasproperty(block, name) && getproperty(block, name) in scenes, [:blockscene, :scene])
    return Pair[:type => nameof(typeof(block)); [name => number(name) for name in names]]
end

# `area` is the place of the scene in the figure: left, bottom, width and height.
function scene_part(description::Description, scene::Scene)
    number = get(description.scenes, UInt64(objectid(scene)), nothing)
    camera = isnothing(number) || !scene.visible[] ? (;) : camera_part(scene, Makie.cameracontrols(scene), number)
    return (; area = first(place_of(scene)), camera..., plots = [plot_part(description, plot) for plot in scene.plots],
        children = [scene_part(description, child) for child in scene.children])
end

# The place of a camera that Makie can move: a `Camera3D`, or the `Camera2D` of a flat scene. The function for the camera is in `gen/makie/camera.jl`,
# which also says what it reads. Makie turns a 3D scene around `axis` when the user drags it to the side.
camera_part(scene::Scene, camera, number) = (;)
function camera_part(scene::Scene, camera::Makie.Camera2D, number)
    (left, low), (right, high) = extrema(camera.area[])
    return (; limits = (left, right, low, high), camera = (; number, settings = "camera_flat", lens = ()))
end
function camera_part(scene::Scene, camera::Makie.Camera3D, number)
    (; eyeposition, lookat, upvector, settings) = camera
    sphere = camera.bounding_sphere[]
    kind = settings.projectiontype[] == Makie.Perspective ? "perspective" : "orthographic"
    return (; axis = settings.fixed_axis[] ? Vec3d(0, 0, upvector[][3] < 0 ? -1 : 1) : normalize(upvector[]),
        eyeposition = eyeposition[], lookat = lookat[], upvector = upvector[],
        camera = (; number, settings = "camera_$(kind)_$(settings.clipping_mode[])", lens = (camera.fov[], camera.near[], camera.far[], sphere.center..., sphere.r)))
end

function plot_part(description::Description, @nospecialize(plot::Plot))
    known = get(description.plots, UInt64(objectid(plot)), nothing)
    changes = isnothing(known) || !known.shows ? (;) : change_part(description, known)
    return (; type = Makie.plotsym(typeof(plot)), visible = plot.visible[], changes..., plots = [plot_part(description, part) for part in plot.plots])
end
function change_part(description::Description, known::KnownPlot)
    plot = known.plot
    attributes = last(plot_attributes(Description(), Makie.parent_scene(plot), plot, plot.attributes))
    values = Dict(attributes)
    ## The points of a text are those of its letters.
    names = plot isa Makie.Text ? (:color,) : (:positions, :color, :linewidth)
    sizes = size_part(plot, values)
    return (; known.number,
        attributes = [Pair[name => attribute_part(description, plot, ARRAY_NAMES[name], values) for name in names if haskey(values, ARRAY_NAMES[name])]; sizes],
        animation = animation_part(description, animation_of(plot), UInt64(objectid(plot))))
end

# The viewer knows a marker by its rectangle, whose size and corner grow with `markersize`. `each` has both for a `markersize` of 1. Markers of
# different sizes can't change.
size_part(plot, values) = Pair[]
function size_part(plot::Scatter, values)
    markersize, rectangle = plot.markersize[], (; size = values["size"], offset = values["offset"])
    ## Makie gives one size as a width and a height.
    is_one = markersize isa VecTypes{2} && markersize[1] == markersize[2] > 0 && !any(value -> value isa Many, rectangle)
    return is_one ? Pair[:markersize => (; value = markersize[1], each = map(value -> value ./ markersize[1], rectangle))] : Pair[]
end

# `takes` says how many numbers each point has in an array of a type.
function attribute_part(description, plot, name, values)
    value = values[name]
    takes = name == "color" ? (haskey(values, "colormap") ? (; f32 = 1, u8 = 4) : (; u8 = 4)) : (; f32 = name == "position" ? 3 : 1)
    value isa Many || return (; name, takes, value = value isa Colorant ? [red(value), green(value), blue(value), Colors.alpha(value)] : value)
    array = first(description.arrays[(UInt64(objectid(plot)), name)])
    many = get(description.new_arrays, array, nothing)
    ## The graphics card computes the first values.
    isnothing(many) && return (; name, takes, value = nothing)
    name == "position" && (takes = (; f32 = many.width))
    return (; name, takes, array, type = type_name(number_type(many)), many.width, size = size(many.values))
end

animation_part(description, ::Nothing, id) = nothing
function animation_part(description, playing::Playing, id)
    parameters = playing.parameters
    return (; number = first(description.animations[id]), words = parameter_words(playing), parameters = Pair[
        name => (; place = parameter_place(playing, name), types = join(word_types(typeof(value))), value = word_values(value)) for (name, value) in pairs(parameters)
    ])
end
# The numbers that a parameter consists of, and a letter for the type of each.
word_types(::Type{Float32}) = ['f']
word_types(::Type{Int32}) = ['i']
word_types(::Type{UInt32}) = ['u']
word_types(type::Type) = reduce(vcat, word_types.(fieldtypes(type)))
word_values(value::Number) = value
word_values(value) = [reinterpret(only(filter(type -> word_types(type) == [letter], (Float32, Int32, UInt32))), word) for (letter, word) in zip(word_types(typeof(value)), words(value))]

# ## JSON

json(::Nothing) = "null"
json(value::Union{Bool, Integer}) = string(value)
json(value::AbstractFloat) = isfinite(value) ? string(Float64(value)) : "null"
## A page must not find the end of the script in a name.
json(text::Union{Symbol, AbstractString}) =
    "\"" * replace(string(text), "\\" => "\\\\", "\"" => "\\\"", "<" => "\\u003c", r"[\x00-\x1f]" => c -> "\\u" * string(UInt8(only(c)); base = 16, pad = 4)) * "\""
json(values::Union{Tuple, AbstractVector}) = "[" * join(json.(values), ",") * "]"
json(object::Union{NamedTuple, AbstractDict, AbstractVector{<:Pair}}) = "{" * join([json(string(name)) * ":" * json(value) for (name, value) in pairs_of(object)], ",") * "}"
pairs_of(object) = pairs(object)
pairs_of(object::AbstractVector) = object

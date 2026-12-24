# # Saving a figure as a web page
#
# `save("<file name>.html", figure)` writes one file, which shows the figure in a browser without Julia:
#
#     ┌ <file name>.html ───────────────────────────────────────────────┐
#     │ picture        the figure as a PNG, which shows at once         │
#     │ description    the bytes of `describe!`, compressed             │
#     │ core           the viewer, `core.wasm`, compressed              │
#     │ script         `host.js`, `core.js` and `saved.js`              │
#     └─────────────────────────────────────────────────────────────────┘
#
# `saved.js` draws the figure from its description with WebGPU, at the size of the window, and then removes the picture. In a browser without
# WebGPU, the picture stays. The reader can turn the 3D scenes of `LScene` by dragging them, and the shaders of an animation run: see `animations.jl`.
#
# TODO: The reader can't zoom an `Axis` or turn an `Axis3`, because Makie computes their ticks and lines anew each time, in Julia.

function Makie.backend_show(screen::Union{Screen, JuliaScreen}, io::IO, ::MIME"text/html", scene::Scene, figure = nothing)
    figure = Makie.get_figure(something(figure, Some(scene)))
    description = Description()
    @lock FIGURE_LOCK begin
        picture = IOBuffer()
        PNGFiles.save(picture, Makie.colorbuffer(screen; figure))
        bytes = with_arrays(describe!(description, scene; figure), description.new_arrays)
        scenes = turning_scene.(Ref(description), filter(has_turning_camera, all_scenes(scene)))
        write_page(io; size = size(scene), title = screen.config.title, color = scene.backgroundcolor[], picture = take!(picture), description = bytes, scenes)
    end
    forget!(description)
    return
end

function write_page(io::IO; size, title, color, picture, description, scenes)
    width, height = size
    folder = web_viewer_folder()
    ## `saved.js` belongs to this version of WgpuMakie, and the others to the viewer, which can be a released one.
    files = [joinpath(folder, "host.js"), joinpath(folder, "core.js"), joinpath(pkgdir(@__MODULE__), "web", "saved.js")]
    title = escape_html(title)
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
    <script type="text/plain" id="core">$(compressed(read(joinpath(folder, "core.wasm"))))</script>
    <script type="text/plain" id="description">$(compressed(description))</script>
    <script type="module">
    $(join(script.(files)))
    showSaved(document.getElementById('figure'), { width: $width, scenes: [$(join(scenes, ", "))] })
    </script>
    </html>
    """)
    return
end

escape_html(text) = replace(text, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")
compressed(bytes) = base64encode(transcode(GzipCompressor, bytes))
# The code of a file for the one script of the page, where all files share their names.
script(path) = replace(read(path, String), r"^import .*$"m => "", r"^export "m => "")

# ## The scenes that the reader can turn

all_scenes(scene::Scene) = [scene; reduce(vcat, all_scenes.(scene.children); init = Scene[])]
has_turning_camera(scene::Scene) = Makie.cameracontrols(scene) isa Makie.Camera3D && scene.visible[]

# What `saved.js` needs to turn the scene as Makie does: the camera, the point in the middle, the axis for a drag to the side and the one for a
# drag up or down, and how steeply the camera looks down, as an angle.
function turning_scene(description::Description, scene::Scene)
    camera = Makie.cameracontrols(scene)
    from_middle = camera.eyeposition[] - camera.lookat[]
    up = camera.settings.fixed_axis[] ? Vec3d(0, 0, camera.upvector[][3] < 0 ? -1 : 1) : normalize(camera.upvector[])
    right = normalize(cross(camera.upvector[], from_middle))
    steepness = asin(clamp(dot(normalize(from_middle), up), -1, 1))
    numbers(values) = "[" * join(Float32.(values), ", ") * "]"
    number, area = description.scenes[UInt64(objectid(scene))], first(place_of(scene))
    return "{ number: $number, area: $(numbers(area)), projectionview: $(numbers(scene.camera.projectionview[])), " *
        "middle: $(numbers(camera.lookat[])), up: $(numbers(up)), right: $(numbers(right)), steepness: $steepness }"
end

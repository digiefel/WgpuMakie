# # Saving a figure as a webpage
#
# `save("<file name>.html", figure)` writes one file, which shows the figure in a browser without Julia:
#
#     ┌ <file name>.html ─────────────────────────────────────────────────────────────┐
#     │ picture        the figure as a PNG, which shows at once                       │
#     │ structure      its scenes and plots, and what can change in each, as JSON     │
#     │ description    the bytes of `describe!`, compressed                           │
#     │ viewer         one JavaScript file: see `web_viewer.jl`                       │
#     │ script         `saved.js`, a short script that uses the viewer                │
#     └───────────────────────────────────────────────────────────────────────────────┘
#
# With a `folder`, what several figures share goes there. The webpage then loads it, so it needs a web server:
#
#     sky.html ─────┬──▶ figures/viewer.js
#     diagram.html ┤
#                  ├──▶ figures/3f0c92….bin        a large array. Its name comes from its content, so two figures with the same array share the file
#                  └──▶ figures/a51c07….png        the picture of a figure
#
# The script draws the figure at the size of the window, and then removes the picture. In a browser without WebGPU, the picture stays. The
# reader can turn, move and zoom scenes without an axis (see `gestures.jl` of the core), and the shaders of an animation run: see `animations.jl`. JavaScript in another webpage can
# load the same file with the viewer, and draw it in its own way: see `figures.js`.
#
# TODO: The limits of an `Axis` and the camera of an `Axis3` can't change in a browser, because Makie computes their ticks and lines anew each time, in
# Julia.

function Makie.backend_show(screen::Screen, io::IO, ::MIME"text/html", scene::Scene, figure = nothing)
    figure = Makie.get_figure(something(figure, Some(scene)))
    ## JavaScript can draw moments between two figures, for which their parts need names.
    description = Description(; transitions = true)
    @lock FIGURE_LOCK begin
        picture = IOBuffer()
        PNGFiles.save(picture, Makie.colorbuffer(screen; figure))
        rectangles = [add_rectangle!(part) for part in all_scenes(scene) if Makie.cameracontrols(part) isa Makie.Camera2D]
        messages = copy(describe!(description, scene; figure))
        file, folder = file_of(io), screen.config.folder
        page = dirname(file)
        isnothing(folder) || (folder = mkpath(joinpath(page, folder)))
        arrays, files = save_arrays(description, page, folder)
        viewer, parts = save_viewer(file, folder, parts_of(description, messages, scene, figure; can_change = !isnothing(folder)))
        contents = object(; size = size(scene), files, parts, free_array = new_number!(description, :array), structure(description, scene, figure)...)
        foreach(Makie.free, rectangles)
        write_page(io; size = size(scene), title = screen.config.title, color = scene.backgroundcolor[], picture = save_picture(take!(picture), page, folder), structure = json(contents),
            description = with_arrays(messages, arrays), viewer)
    end
    forget!(description)
    return
end

# The rectangle with which the user zooms a flat scene, hidden until `web/control.js` shows it. It is the one that `RectangleZoom` of Makie draws in an `Axis`, which
# darkens the scene around it. Its points are the corners of the scene, and then those of the rectangle, in pixels. The figure in Julia has it only
# while it is saved, and the windows that show the figure don't get it.
function add_rectangle!(scene::Scene)
    corners = Point2f[(0, 0), (1, 0), (1, 1), (0, 1)]
    faces = [1 2 5; 5 2 6; 2 3 6; 6 3 7; 3 4 7; 7 4 8; 4 1 8; 8 1 5]
    part = Scene(scene; current_screens = Makie.MakieScreen[])
    rectangle = mesh!(part, [corners; corners], faces; space = :pixel, color = (:black, 0.2), shading = NoShading, transparency = true, overdraw = true, visible = false)
    translate!(rectangle, 0, 0, 1000)
    return part
end

# The file that `save` writes. Makie gives the backend only the open file, which has its path in its name.
file_of(io::IO) = joinpath(pwd(), "figure.html")
file_of(io::IOContext) = file_of(io.io)
function file_of(io::IOStream)
    path = match(r"^<file (.*)>$"s, io.name)
    return isnothing(path) ? joinpath(pwd(), "figure.html") : abspath(path[1])
end
address(file, page) = replace(relpath(file, page), '\\' => '/')

function write_page(io::IO; size, title, color, picture, structure, description, viewer)
    width, height = size
    title = escape_html(title)
    script = read(joinpath(pkgdir(@__MODULE__), "web", "saved.js"), String)
    print(io, """
    <!doctype html>
    <html lang="en">
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width">
    <title>$title</title>
    <style>
    body { margin: 0; height: 100vh; height: 100dvh; display: grid; place-items: center; overflow: hidden; background: #$(Colors.hex(RGB(color))) }
    #figure { user-select: none; -webkit-user-select: none; -webkit-touch-callout: none; position: relative; width: min(100vw, 100vh * $width / $height); width: min(100vw, 100dvh * $width / $height); aspect-ratio: $width / $height }
    #figure > * { position: absolute; width: 100%; height: 100% }
    </style>
    <div id="figure"><img alt="$title" src="$picture"></div>
    <script type="application/json" id="structure">$structure</script>
    <script type="text/plain" id="description">$(compressed(description))</script>
    <script type="importmap">{ "imports": { "viewer": "$viewer" } }</script>
    <script type="module">
    $script</script>
    </html>
    """)
    return
end

escape_html(text) = replace(text, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;", "\"" => "&quot;")
compressed(bytes) = base64encode(transcode(GzipCompressor, bytes))

# ## The arrays

# From how many bytes on an array gets a file of its own.
const LARGE_ARRAY = 16 * 1024

# The address of the picture: the picture itself, or a file in the folder. A webpage that draws the figure itself then doesn't load it.
save_picture(png, page, folder::Nothing) = "data:image/png;base64,$(base64encode(png))"
function save_picture(png, page, folder)
    file = joinpath(folder, bytes2hex(sha256(png))[1:16] * ".png")
    write(file, png)
    return address(file, page)
end

# Save the large arrays. Returns those that stay in the HTML file, and the addresses of the files of the others by their numbers.
save_arrays(description, page, folder::Nothing) = description.new_arrays, Dict{String, Any}()
# Entries that lie next to each other have similar bytes at the same places, so an array is much smaller after compression if the file has all first bytes
# of its entries, then all second bytes, and so on. `figures.js` puts them back.
#
#     entries    a₁a₂a₃  b₁b₂b₃  c₁c₂c₃
#     file       a₁b₁c₁  a₂b₂c₂  a₃b₃c₃
function save_arrays(description, page, folder)
    arrays, own = description.new_arrays, sums(description)
    goes_out(number, many) = Desktop.count_bytes(many) >= LARGE_ARRAY && number ∉ own
    files = Dict{String, Any}()
    for (number, many) in arrays
        goes_out(number, many) || continue
        bytes = array_bytes(many)
        file = joinpath(folder, bytes2hex(sha256(bytes))[1:16] * ".bin")
        width = length(bytes) ÷ length(many.values)
        isfile(file) || write(file, transcode(GzipCompressor, vec(permutedims(reshape(bytes, width, :)))))
        files[string(number)] = (; file = address(file, page), width)
    end
    return filter(((number, many),) -> !goes_out(number, many), arrays), files
end
# The arrays to which an animation adds. It does so in their own buffer, so two figures can't share it.
function sums(description)
    numbers = Set{UInt32}()
    for (id, known) in description.plots
        (; playing) = animation_of(known.plot)
        isnothing(playing) && continue
        for program in playing.programs, name in program.adds
            push!(numbers, first(description.arrays[array_key(id, name)]))
        end
    end
    return numbers
end

# ## The structure
#
# What JavaScript can read and change in a figure, and what `figures.js` needs for it. It has the structure of the figure in Makie. This is that of a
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

# An object of JSON. One type for all of them, whatever they hold, so that Julia compiles the writing of JSON once.
object(; values...) = Dict{Symbol, Any}(values)

all_scenes(scene::Scene) = [scene; reduce(vcat, all_scenes.(scene.children); init = Scene[])]

function structure(description::Description, root::Scene, figure)
    scenes = all_scenes(root)
    return object(; scene = scene_part(description, root), content = isnothing(figure) ? [] : [block_part(block, scenes) for block in figure.content])
end
function block_part(block, scenes)
    function number(name)
        place = hasproperty(block, name) ? findfirst(==(getproperty(block, name)), scenes) : nothing
        return isnothing(place) ? nothing : place - 1
    end
    return object(; type = nameof(typeof(block)), blockscene = number(:blockscene), scene = number(:scene))
end

# `area` is the place of the scene in the figure: left, bottom, width and height.
function scene_part(description::Description, scene::Scene)
    number = get(description.scenes, UInt64(objectid(scene)), nothing)
    camera = isnothing(number) || !scene.visible[] ? object() : camera_part(scene, Makie.cameracontrols(scene), number)
    return object(; area = first(place_of(scene)), camera..., plots = [plot_part(description, plot) for plot in scene.plots],
        children = [scene_part(description, child) for child in scene.children])
end

# The place of a camera that Makie can move: a `Camera3D`, or the `Camera2D` of a flat scene. The function for the camera is in `gen/core/makie.jl`,
# which also says what it reads.
camera_part(scene::Scene, camera, number) = object()
function camera_part(scene::Scene, camera::Makie.Camera2D, number)
    (left, low), (right, high) = extrema(camera.area[])
    return object(; limits = (left, right, low, high), camera = object(; number, settings = "camera_flat", lens = (),
        controls = object(; presses = steps_of((; turns = false, shifts = camera.panbutton[], zooms = camera.zoombutton[])), speeds = (1, 1, -log(1 - camera.zoomspeed[]) / STEPS_PER_SCROLL, true))))
end
function camera_part(scene::Scene, camera::Makie.Camera3D, number)
    (; eyeposition, lookat, upvector, settings, controls) = camera
    sphere = camera.bounding_sphere[]
    return object(; eyeposition = eyeposition[], lookat = lookat[], upvector = upvector[],
        camera = object(; number, settings = camera_name(camera), lens = (camera.fov[], camera.near[], camera.far[], sphere.center..., sphere.r),
            is_perspective = settings.projectiontype[] == Makie.Perspective, has_fixed_axis = settings.fixed_axis[], is_around_lookat = settings.rotation_center[] === :lookat,
            is_cad = settings.cad[], is_static = settings.clipping_mode[] === :static, is_adaptive = settings.clipping_mode[] === :adaptive, limits = limits_of_scene(scene),
            circles = sum(settings.circular_rotation[] .* (1, 2, 4)), key_speeds = (settings.keyboard_translationspeed[], settings.keyboard_rotationspeed[], settings.keyboard_zoomspeed[]),
            controls = object(; presses = steps_of(map(name -> controls[name][], CONTROLS)),
                speeds = (settings.mouse_rotationspeed[], settings.mouse_translationspeed[], log(1 + 0.1 * settings.mouse_zoomspeed[]) / STEPS_PER_SCROLL, settings.zoom_shift_lookat[] || settings.cad[]))))
end
# The box that Makie's `center!(scene)` shows, from its lowest corner on, with its widths. Without data, it has no size, and then `update_cam!` does nothing.
function limits_of_scene(scene)
    box = Makie.boundingbox(scene, Makie.not_in_data_space)
    all(isfinite, (minimum(box)..., Makie.widths(box)...)) || return zeros(6)
    margin = 0.01 .* Makie.widths(box)
    return [minimum(box) .- margin; Makie.widths(box) .+ 2margin]
end
# A wheel scrolls a webpage by about 100 pixels at a time, for which `web/user.js` counts 2.5 steps. Makie counts one, and zooms by `(1 - zoomspeed)` for it, or in
# 3D by `1 / (1 + 0.1 * mouse_zoomspeed)`.
const STEPS_PER_SCROLL = 2.5
# The settings of a `Camera3D` that say which keys and buttons do what, in the order of `gestures.jl` and of `MOVEMENTS` in `gen/core/makie.jl`.
const CONTROLS = (:rotation_button, :translation_button, :scroll_mod, :reset, :reposition_button, :fix_x_key, :fix_y_key, :fix_z_key, :right_key, :left_key, :up_key, :down_key, :backward_key,
    :forward_key, :tilt_up_key, :tilt_down_key, :pan_left_key, :pan_right_key, :roll_counterclockwise_key, :roll_clockwise_key, :zoom_out_key, :zoom_in_key, :increase_fov_key, :decrease_fov_key)
# These settings as the core reads them: see `is_on` in `gestures.jl`. A flat scene has only the first three.
function steps_of(settings)
    settings = (settings..., ntuple(Returns(false), length(CONTROLS) - length(settings))...)
    return reduce(vcat, ([length(steps); steps] for steps in map(steps_of_setting, settings)))
end
# These are not keys: `is_on` has a copy of the numbers.
const SIGNS = (off = 1000, on = 1001, and = 1002, or = 1003, not = 1004, exactly = 1005)
steps_of_setting(is_on::Bool) = [is_on ? SIGNS.on : SIGNS.off]
steps_of_setting(button::Union{Keyboard.Button, Mouse.Button}) = [Int(button)]
steps_of_setting(both::Makie.And) = [steps_of_setting(both.left); steps_of_setting(both.right); SIGNS.and]
steps_of_setting(either::Makie.Or) = [steps_of_setting(either.left); steps_of_setting(either.right); SIGNS.or]
steps_of_setting(other::Makie.Not) = [steps_of_setting(other.x); SIGNS.not]
steps_of_setting(all::Union{Set, Vector, Tuple}) = foldl((steps, one) -> [steps; steps_of_setting(one); SIGNS.and], all; init = steps_of_setting(true))
steps_of_setting(only::Makie.Exclusively) = [steps_of_setting(only.x); SIGNS.exactly + length(only.x); SIGNS.and]
# The function of `gen/core/makie.jl` for a camera with these settings.
camera_name(camera::Makie.Camera3D) = "camera_$(camera.settings.projectiontype[] == Makie.Perspective ? "perspective" : "orthographic")_$(camera.settings.clipping_mode[])"

function plot_part(description::Description, @nospecialize(plot::Plot))
    known = get(description.plots, UInt64(objectid(plot)), nothing)
    changes = isnothing(known) || !known.shows ? object() : change_part(description, known)
    return object(; type = Makie.plotsym(typeof(plot)), visible = plot.visible[], changes..., plots = [plot_part(description, part) for part in plot.plots])
end
function change_part(description::Description, known::KnownPlot)
    plot = known.plot
    values = Dict(last(plot_attributes(Description(), Makie.parent_scene(plot), plot, plot.attributes)))
    ## The points of a text are those of its letters.
    names = plot isa Makie.Text ? (:color,) : (:positions, :color, :linewidth)
    attributes = Dict{Symbol, Any}(name => attribute_part(description, plot, ARRAY_NAMES[name], values) for name in names if haskey(values, ARRAY_NAMES[name]))
    size = size_part(plot, values)
    isnothing(size) || (attributes[:markersize] = size)
    return object(; known.number, attributes, shader = shader_part(description, plot))
end

# The viewer knows a marker by its rectangle, whose size and corner grow with `markersize`. `each` has both for a `markersize` of 1. Markers of
# different sizes can't change.
size_part(plot, values) = nothing
function size_part(plot::Scatter, values)
    markersize, rectangle = plot.markersize[], (; size = values["size"], offset = values["offset"])
    ## Makie gives one size as a width and a height.
    is_one = markersize isa VecTypes{2} && markersize[1] == markersize[2] > 0 && !any(value -> value isa Many, rectangle)
    return is_one ? object(; value = markersize[1], each = map(value -> value ./ markersize[1], rectangle)) : nothing
end

# `takes` says how many numbers each point has in an array of a type.
function attribute_part(description, plot, name, values)
    value = values[name]
    takes = name == "color" ? (haskey(values, "colormap") ? (; f32 = 1, u8 = 4) : (; u8 = 4)) : (; f32 = name == "position" ? 3 : 1)
    value isa Many || return object(; name, takes, value = value isa Colorant ? [red(value), green(value), blue(value), Colors.alpha(value)] : value)
    array = first(description.arrays[(UInt64(objectid(plot)), name)])
    name == "position" && (takes = (; f32 = value.width))
    return object(; name, takes, array, type = type_name(number_type(value)), size = size(value.values), is_computed = !has_values(value))
end

# The parameters of the functions of a plot, whether these belong to an animation or to the transition to this figure. `number` is that of the
# animation, if it has a function for elements.
function shader_part(description, plot)
    playing, transition = animation_of(plot).playing, transition_of(plot)
    shader = something(playing, animation_of(plot).painter, transition.step, transition.painter, Some(nothing))
    isnothing(shader) && return nothing
    (; values) = shader.parameters
    parameters = Dict(name => (; place = parameter_place(values, name), types = word_types(typeof(value))) for (name, value) in pairs(values))
    isnothing(playing) && return object(; words = words(values), parameters)
    return object(; number = first(description.animations[UInt64(objectid(plot))]), words = parameter_words(playing), parameters)
end
# Where the parameter `name` begins among all of them on the graphics card, counted from 0 in numbers of 32 bits.
parameter_place(values::NamedTuple, name::Symbol) = Int(fieldoffset(typeof(values), Base.fieldindex(typeof(values), name))) ÷ 4
# A letter for the type of each number that a parameter consists of.
word_types(::Type{Float32}) = "f"
word_types(::Type{Int32}) = "i"
word_types(::Type{UInt32}) = "u"
word_types(type::Type) = join(word_types.(fieldtypes(type)))

# The text goes into the script of an HTML file. If a name contained the end tag of a script, the script would stop there.
json(contents) = replace(JSON.json(contents; allownan = true, nan = "null", inf = "null", ninf = "null"), "<" => "\\u003c")

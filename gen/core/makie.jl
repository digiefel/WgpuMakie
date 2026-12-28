# # Makie's camera in a browser
#
# JavaScript can move the camera of a 3D scene without Julia: `scene.change({ eyeposition: [4, 0, 2] })`. The matrices that the viewer draws
# with then come from Makie's own function, `update_cam!(scene, camera)`. It works on a `Scene` and a `Camera3D`, which don't exist in a browser. So
# this file gives it two types that look like them to the function, but whose values are numbers in the memory that JavaScript shares with the function:
#
#     place   0            3        6          9    10    11   12             16               18           34
#             eyeposition  lookat   upvector   fov  near  far  sphere         size of scene    projection   projectionview
#             └────────────────────────── JavaScript writes these ─────────────────────────┘   └─ and reads these ───────┘
#
# A flat scene has a `Camera2D`, which knows only its limits. Makie's method for it reads these:
#
#     place   0      1       2     3      4
#             left   right   low   high   size of scene
#
# The method for these types has the code of Makie's method, taken from its source when `build.jl` runs. So it follows Makie when Makie changes.
#
# Makie's functions that turn, move and zoom a camera are here in the same way. They change the numbers of the camera, and `web/figures.js` then asks
# for new matrices. A flat scene moves with the functions of `src/camera.jl`.
using LinearAlgebra: LinearAlgebra, cross, normalize
using Makie
using Makie: Camera2D, Camera3D, Mat4d, Rect, Rect2d, Rect3d, Vec2d, Vec3d, VecTypes, Sphere
include(joinpath(ROOT, "src", "camera.jl"))

# One value in the shared memory. It is read and written like an `Observable`. `Address` is a number of 64 bits, because the compiler would
# give a pointer the 32 bits of WebAssembly, and Julia's types have 64 for it.
struct Place{T}
    address::Address
end
Place{T}(numbers::Address, at) where {T} = Place{T}(numbers + (8at) % Address)
Base.getindex(place::Place{T}) where {T} = unsafe_load(Ptr{T}(place.address))
Base.setindex!(place::Place{T}, value) where {T} = (unsafe_store!(Ptr{T}(place.address), convert(T, value)); value)
Makie.to_value(place::Place) = place[]

# A setting that is known when the function is compiled, so that only the code for it stays.
struct Setting{value} end
Base.getindex(::Setting{value}) where {value} = value

# A value that is read like an `Observable`.
struct Fixed{T}
    value::T
end
Base.getindex(fixed::Fixed) = fixed.value
Makie.to_value(fixed::Fixed) = fixed.value
Makie.to_value(::Setting{value}) where {value} = value

# A function gets one address for the whole camera, and each value has a fixed place after it. With an address for each value, the compiled functions would hand them all to each other.
struct PageCamera{Settings, Controls}
    settings::Settings
    controls::Controls
    numbers::Address
end
@inline Base.getproperty(camera::PageCamera, name::Symbol) = value_of(camera, Val(name))
# `@extractvalue` of Makie reads the fields with this function.
@inline Makie.getindex_value(camera::PageCamera, name::Symbol) = Makie.to_value(value_of(camera, Val(name)))
@inline value_of(camera, ::Val{name}) where {name} = getfield(camera, name)
for (name, type, at) in ((:eyeposition, Vec3d, 0), (:lookat, Vec3d, 3), (:upvector, Vec3d, 6), (:fov, Float64, 9), (:near, Float64, 10), (:far, Float64, 11), (:bounding_sphere, Sphere{Float64}, 12))
    @eval @inline value_of(camera, ::Val{$(QuoteNode(name))}) = Place{$type}(getfield(camera, :numbers), $at)
end
# Where the function leaves what it has computed. The viewer needs only the matrices.
struct Matrices
    projection::Place{Mat4d}
    projectionview::Place{Mat4d}
end
struct Unused end
Base.setindex!(::Unused, value) = value
Base.getproperty(::Matrices, name::Symbol) = Unused()
Makie.set_proj_view!(to::Matrices, projection, view) = (getfield(to, :projection)[] = projection; getfield(to, :projectionview)[] = projection * view; nothing)

# The limits of a flat scene, as the rectangle that Makie wants.
struct Limits
    address::Address
end
function Base.getindex(limits::Limits)
    left, right, low, high = (Place{Float64}(limits.address, i)[] for i in 0:3)
    return Rect2d(left, low, right - left, high - low)
end
function Base.setindex!(limits::Limits, area::Rect2d)
    (left, low), (right, high) = extrema(area)
    foreach((i, value) -> Place{Float64}(limits.address, i)[] = value, 0:3, (left, right, low, high))
    return area
end
struct PageCamera2D
    area::Limits
    last_area::Unused
end

struct PageScene
    size::Place{Vec2d}
    camera::Matrices
    ## The place of the mouse, counted from the lower left corner of the scene.
    mouse::Vec2d
end
PageScene(size, camera) = PageScene(size, camera, Vec2d(0))
Base.size(scene::PageScene) = Tuple(scene.size[])
Base.size(scene::PageScene, i) = scene.size[][i]
Makie.viewport(scene::PageScene) = Fixed(Rect2d(Vec2d(0), scene.size[]))
Makie.mouseposition_px(scene::PageScene) = scene.mouse
Makie.widths(scene::PageScene) = scene.size[]
Makie.camera(scene::PageScene) = scene.camera

# Give `f` a method for these types with the code of the method that it has for `types`. The arguments after `new_types` stay as they are. `changes` replaces parts of the
# code, each `before => after`.
function copy_method!(f, types, new_types, changes...)
    path, line = functionloc(f, types)
    lines = readlines(path; keep = true)
    source = Meta.parse(join(lines[line:end]), 1)[1]
    signature = source.args[1]
    for (i, type) in enumerate(new_types)
        argument = signature.args[i + 1]
        signature.args[i + 1] = :($(argument isa Symbol ? argument : argument.args[1])::$type)
    end
    signature.args[1] = GlobalRef(parentmodule(f), nameof(f))
    for (before, after) in changes
        changed = replace_in(source, before => after)
        changed == source && error("`$(nameof(f))` of Makie has no `$before` any more")
        source = changed
    end
    ## Several functions of this file call the same one, so it stays a function of its own.
    return Core.eval(parentmodule(f), :(@noinline $source))
end
replace_in(code, (before, after)) = code == before ? after : code isa Expr ? Expr(code.head, (replace_in(part, before => after) for part in code.args)...) : code
copy_method!(Makie.update_cam!, (Scene, Camera3D), (PageScene, PageCamera))
copy_method!(Makie.update_cam!, (Scene, Camera2D), (PageScene, PageCamera2D))
# This one places the camera so that a box is in view. A setting can't be a `Symbol` that only the user knows, so these are true or false. JavaScript asks for the matrices afterwards.
const NO_UPDATE = :(update_cam!(scene, cam)) => nothing
copy_method!(Makie.update_cam!, (Scene, Camera3D, Rect, Bool), (PageScene, PageCamera), NO_UPDATE,
    :(cam.settings.clipping_mode[] === :static) => :(cam.settings.is_static[]), :(cam.settings.clipping_mode[] === :adaptive) => :(cam.settings.is_adaptive[]))

# A setting that is off, or no key that is down.
const OFF = UInt32(0)
# The keys of a `Camera3D`. The core of the viewer knows which of them are down, and gives them as the bits of a number, in this order.
const AXES = (:fix_x_key, :fix_y_key, :fix_z_key)
const MOVEMENTS = (:right_key, :left_key, :up_key, :down_key, :backward_key, :forward_key, :tilt_up_key, :tilt_down_key, :pan_left_key, :pan_right_key,
    :roll_counterclockwise_key, :roll_clockwise_key, :zoom_out_key, :zoom_in_key, :increase_fov_key, :decrease_fov_key)
struct Keys
    bits::UInt32
end
for (i, name) in enumerate((AXES..., MOVEMENTS...))
    @eval @inline is_down(keys, ::Val{$(QuoteNode(name))}) = (keys.bits >> $(i - 1)) & 1 == 1
end
@inline Makie.getindex_value(keys::Keys, name::Symbol) = is_down(keys, Val(name))
keys_down(axes::UInt32, movements::UInt32 = OFF) = Keys(axes | movements << length(AXES))
Makie.ispressed(::PageScene, is_down::Bool) = is_down
copy_method!(Makie._rotate_cam!, (Scene, Camera3D, Vec3d, Bool), (PageScene, PageCamera), :(rotation_center === :lookat) => :rotation_center)
copy_method!(Makie._translate_cam!, (Scene, Camera3D, Vec3d), (PageScene, PageCamera))
copy_method!(Makie._zoom!, (Scene, Camera3D, Float64, Bool, Bool), (PageScene, PageCamera))
copy_method!(Makie.on_pulse, (Scene, Camera3D, Float64), (PageScene, PageCamera), NO_UPDATE)

matrices(numbers::Address) = Matrices(Place{Mat4d}(numbers, 18), Place{Mat4d}(numbers, 34))
camera(numbers::Address, settings, controls = (;)) = PageCamera(settings, controls, numbers)
space(numbers::Address, mouse = Vec2d(0)) = PageScene(Place{Vec2d}(numbers, 16), matrices(numbers), mouse)
camera_flat(numbers::Address) = (Makie.update_cam!(PageScene(Place{Vec2d}(numbers, 4), matrices(numbers)), flat(numbers)); nothing)
flat(numbers::Address) = PageCamera2D(Limits(numbers), Unused())

# One function for each pair of settings that a camera can have, for example `camera_perspective_adaptive`.
const PROJECTIONS = (perspective = Makie.Perspective, orthographic = Makie.Orthographic)
const CLIPPING = (:static, :view_relative, :bbox_relative, :adaptive)
const CAMERAS = [
    let settings = (; projectiontype = Setting{kind}(), clipping_mode = Setting{clipping}())
        @eval $(Symbol(:camera_, name, :_, clipping))(numbers::Address) = (Makie.update_cam!(space(numbers), camera(numbers, $settings)); nothing)
    end for (name, kind) in pairs(PROJECTIONS) for clipping in CLIPPING
]

# ## Turn, move and zoom
#
# `mouse_x` and `mouse_y` are the place of the mouse in the scene, from its lower left corner, in the same units as its size. Settings that are on or off come as 0 or 1. The
# keys come as bits: `axes` in the order of `AXES`, and `movements` in that of `MOVEMENTS`. `circles` has the bits for the axes of `circular_rotation`.
function rotate(numbers::Address, x::Float64, y::Float64, z::Float64, has_fixed_axis::UInt32, is_around_lookat::UInt32, axes::UInt32, circles::UInt32, mouse_x::Float64, mouse_y::Float64)
    seen = camera(numbers, settings(OFF, has_fixed_axis, is_around_lookat, circles), keys_down(axes))
    Makie._rotate_cam!(space(numbers, Vec2d(mouse_x, mouse_y)), seen, Vec3d(x, y, z), circles != 0)
    return nothing
end
function translate(numbers::Address, x::Float64, y::Float64, z::Float64, axes::UInt32)
    Makie._translate_cam!(space(numbers), camera(numbers, settings(OFF), keys_down(axes)), Vec3d(x, y, z))
    return nothing
end
function zoom(numbers::Address, step::Float64, mouse_x::Float64, mouse_y::Float64, is_perspective::UInt32, is_cad::UInt32)
    Makie._zoom!(space(numbers, Vec2d(mouse_x, mouse_y)), camera(numbers, settings(is_perspective), keys_down(OFF)), step, is_cad == 1, true)
    return nothing
end
# Move as Makie does in `seconds` while these keys are down.
function fly(numbers::Address, seconds::Float64, movements::UInt32, axes::UInt32, is_perspective::UInt32, has_fixed_axis::UInt32, is_around_lookat::UInt32,
        translationspeed::Float64, rotationspeed::Float64, zoomspeed::Float64)
    seen = camera(numbers, settings(is_perspective, has_fixed_axis, is_around_lookat, OFF, (translationspeed, rotationspeed, zoomspeed)), keys_down(axes, movements))
    Makie.on_pulse(space(numbers), seen, seconds)
    return nothing
end
# All of them get the same type of settings, so that the compiler makes only one version of Makie's functions.
settings(is_perspective, has_fixed_axis = OFF, is_around_lookat = OFF, circles = OFF, speeds = (0.0, 0.0, 0.0)) = (; projectiontype = projection(is_perspective),
    fixed_axis = Fixed(has_fixed_axis == 1), rotation_center = Fixed(is_around_lookat == 1), circular_rotation = ntuple(i -> (circles >> (i - 1)) & 1 == 1, Val(3)),
    keyboard_translationspeed = Fixed(speeds[1]), keyboard_rotationspeed = Fixed(speeds[2]), keyboard_zoomspeed = Fixed(speeds[3]))
projection(is_perspective) = Fixed(is_perspective == 1 ? Makie.Perspective : Makie.Orthographic)
# Show the box from `x`, `y` and `z` on with these widths, as `center!(scene)` does. Two of Makie's settings for `clipping_mode` ask for other clip planes.
function show_all(numbers::Address, is_perspective::UInt32, is_static::UInt32, is_adaptive::UInt32, x::Float64, y::Float64, z::Float64, width::Float64, depth::Float64, height::Float64)
    settings = (; projectiontype = projection(is_perspective), is_static = Fixed(is_static == 1), is_adaptive = Fixed(is_adaptive == 1))
    Makie.update_cam!(space(numbers), camera(numbers, settings), Rect3d(x, y, z, width, depth, height), true)
    return nothing
end
# Look at the point that the graphics card has drawn at this place, whose depth is from 0 to 1. Makie finds this point from the data of the plot, which a browser has only
# on the graphics card. The projection is that of the last call of `camera_…`.
function look_at(numbers::Address, mouse_x::Float64, mouse_y::Float64, depth::Float64)
    seen, P = camera(numbers, (;)), matrices(numbers)
    P = getfield(P, :projection)[]
    x, y = 2 .* Vec2d(mouse_x, mouse_y) ./ space(numbers).size[] .- 1
    ## The place as the camera sees it, where z points at the user.
    near = 2depth - 1
    z = (P[3, 4] - near * P[4, 4]) / (near * P[4, 3] - P[3, 3])
    w = P[4, 3] * z + P[4, 4]
    u_z = normalize(seen.eyeposition[] - seen.lookat[])
    u_x = normalize(cross(seen.upvector[], u_z))
    point = seen.eyeposition[] + x * w / P[1, 1] * u_x + y * w / P[2, 2] * cross(u_z, u_x) + z * u_z
    seen.eyeposition[] += point - seen.lookat[]
    seen.lookat[] = point
    return nothing
end
# The length in the data of one unit of the figure, at the point that the camera looks at.
function unit(numbers::Address, is_perspective::UInt32)
    length(projectiontype) = Makie._compute_diff(1.0, projectiontype, camera(numbers, (;)), space(numbers))
    return is_perspective == 1 ? length(Setting{Makie.Perspective}()) : length(Setting{Makie.Orthographic}())
end
translate_flat(numbers::Address, x::Float64, y::Float64) = move_limits!(flat(numbers), Vec2d(x, y))
zoom_flat(numbers::Address, x_step::Float64, y_step::Float64, x::Float64, y::Float64) = zoom_limits!(flat(numbers), Vec2d(x_step, y_step), Vec2d(x, y) ./ Place{Vec2d}(numbers, 4)[])

const MOVES = [
    (rotate, (Address, Float64, Float64, Float64, UInt32, UInt32, UInt32, UInt32, Float64, Float64)), (translate, (Address, Float64, Float64, Float64, UInt32)),
    (zoom, (Address, Float64, Float64, Float64, UInt32, UInt32)), (fly, (Address, Float64, UInt32, UInt32, UInt32, UInt32, UInt32, Float64, Float64, Float64)),
    (show_all, (Address, UInt32, UInt32, UInt32, Float64, Float64, Float64, Float64, Float64, Float64)), (look_at, (Address, Float64, Float64, Float64)), (unit, (Address, UInt32)),
    (translate_flat, (Address, Float64, Float64)), (zoom_flat, (Address, Float64, Float64, Float64, Float64)),
]

# How many numbers JavaScript makes room for.
camera_numbers() = UInt32(50)

const MAKIE_FUNCTIONS = [(camera_numbers, ()); (camera_flat, (Address,)); [(f, (Address,)) for f in CAMERAS]; MOVES]

# ## What the compiler can't take from Makie and Julia

# An error of Julia ends the function with an error in JavaScript. So its message is never made.
@override @noinline Base.error(parts::Vararg{Any, N}) where {N} = end_program()
@override Base.string(parts::Vararg{Union{String, Float64}, N}) where {N} = ""
@override @noinline Core.DomainError(value, message) = end_program()
# Each reader of a webpage downloads these functions. Julia's own ones for angles are exact to the last digit for any angle, and take half of the file. A camera needs one sine, right to 13 digits
# for up to a hundred turns: it takes off the half turns, and adds up ten terms of the series x - x^3/6 + x^5/120 - …
@override @noinline function Base.sin(x::Float64)
    half_turns = round(x / pi)
    x -= half_turns * pi
    result = term = x
    for i in 1:10
        term *= -x * x / (2i * (2i + 1))
        result += term
    end
    return iseven(unsafe_trunc(Int32, half_turns)) ? result : -result
end
@override Base.cos(x::Float64) = sin(x + pi / 2)
@override Base.sincos(x::Float64) = (sin(x), cos(x))
@override Base.tan(x::Float64) = sin(x) / cos(x)
@override Base.tand(x::Float64) = tan(x * (pi / 180))
# StaticArrays scales a vector first, so that its length is right also beyond 10^150.
@override LinearAlgebra.norm(v::Vec3d) = sqrt(v[1]^2 + v[2]^2 + v[3]^2)
@override LinearAlgebra.normalize(v::Vec3d) = v / LinearAlgebra.norm(v)
# Julia's own code for a whole power is exact for large ones, and takes 2 kB. The keys only need the powers -1, 0 and 1.
@override function Base.:^(x::Float64, n::Int)
    power = 1.0
    for _ in 1:abs(n)
        power *= x
    end
    return n < 0 ? 1 / power : power
end

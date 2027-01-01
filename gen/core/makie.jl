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
using LinearAlgebra: LinearAlgebra
using Makie
using Makie: Camera2D, Camera3D, Mat4d, Rect, Rect2d, Rect3d, Vec2d, Vec3d, VecTypes, Sphere
include(joinpath(ROOT, "src", "camera.jl"))

# One value in the shared memory. It is read and written like an `Observable`. An `Address` is a number and not a pointer, because pointers have 32 bits in
# WebAssembly, while Julia compiles this code for pointers of 64.
struct Place{T}
    address::Address
end
Place{T}(numbers::Address, at) where {T} = Place{T}(numbers + (8at) % Address)
Base.getindex(place::Place{T}) where {T} = unsafe_load(Ptr{T}(place.address % UInt))
Base.setindex!(place::Place{T}, value) where {T} = (unsafe_store!(Ptr{T}(place.address % UInt), convert(T, value)); value)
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

struct PageCamera{Settings, Controls}
    settings::Settings
    controls::Controls
    eyeposition::Place{Vec3d}
    lookat::Place{Vec3d}
    upvector::Place{Vec3d}
    fov::Place{Float64}
    near::Place{Float64}
    far::Place{Float64}
    bounding_sphere::Place{Sphere{Float64}}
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

# Give `f` a method for these types with the code of the method that it has for `types`. The arguments after `new_types` stay as they are.
function copy_method!(f, types, new_types)
    path, line = functionloc(f, types)
    lines = readlines(path; keep = true)
    source = Meta.parse(join(lines[line:end]), 1)[1]
    signature = source.args[1]
    for (i, type) in enumerate(new_types)
        argument = signature.args[i + 1]
        signature.args[i + 1] = :($(argument isa Symbol ? argument : argument.args[1])::$type)
    end
    signature.args[1] = GlobalRef(parentmodule(f), nameof(f))
    return Core.eval(parentmodule(f), source)
end
copy_method!(Makie.update_cam!, (Scene, Camera3D), (PageScene, PageCamera))
copy_method!(Makie.update_cam!, (Scene, Camera3D, Rect, Bool), (PageScene, PageCamera))
copy_method!(Makie.update_cam!, (Scene, Camera2D), (PageScene, PageCamera2D))

# What a `Camera3D` says about the keys that keep a movement to one axis. JavaScript knows which keys are down, and gives 1 for each of these that is.
axis_keys(x::UInt32, y::UInt32, z::UInt32) = (fix_x_key = Fixed(x == 1), fix_y_key = Fixed(y == 1), fix_z_key = Fixed(z == 1))
Makie.ispressed(::PageScene, is_down::Bool) = is_down
copy_method!(Makie._rotate_cam!, (Scene, Camera3D, Vec3d, Bool), (PageScene, PageCamera))
copy_method!(Makie._translate_cam!, (Scene, Camera3D, Vec3d), (PageScene, PageCamera))
copy_method!(Makie._zoom!, (Scene, Camera3D, Float64, Bool, Bool), (PageScene, PageCamera))

matrices(numbers::Address) = Matrices(Place{Mat4d}(numbers, 18), Place{Mat4d}(numbers, 34))
camera(numbers::Address, settings, controls = (;)) = PageCamera(settings, controls, Place{Vec3d}(numbers, 0), Place{Vec3d}(numbers, 3), Place{Vec3d}(numbers, 6),
    Place{Float64}(numbers, 9), Place{Float64}(numbers, 10), Place{Float64}(numbers, 11), Place{Sphere{Float64}}(numbers, 12))
space(numbers::Address, mouse = Vec2d(0)) = PageScene(Place{Vec2d}(numbers, 16), matrices(numbers), mouse)
camera_flat(numbers::Address) = (Makie.update_cam!(PageScene(Place{Vec2d}(numbers, 4), matrices(numbers)), flat(numbers)); nothing)
flat(numbers::Address) = PageCamera2D(Limits(numbers), Unused())

# One function for each pair of settings that a camera can have, for example `camera_perspective_adaptive`.
# Share one compiled helper per clipping mode across perspective and orthographic projections; `clipping_mode`
# stays compile-time because Makie compares it against `Symbol`s.
const PROJECTIONS = (perspective = Makie.Perspective, orthographic = Makie.Orthographic)
const CLIPPING = (:static, :view_relative, :bbox_relative, :adaptive)
const ProjectionKind = typeof(Makie.Perspective)
for clipping in CLIPPING
    settings = :((; projectiontype = Fixed(kind), clipping_mode = Setting{$(QuoteNode(clipping))}()))
    @eval @noinline $(Symbol(:update_cam_3d_, clipping))(numbers::Address, kind::ProjectionKind) =
        (Makie.update_cam!(space(numbers), camera(numbers, $settings)); nothing)
    @eval @noinline $(Symbol(:center_cam_3d_, clipping))(numbers::Address, kind::ProjectionKind, x::Float64, y::Float64, z::Float64, width::Float64, depth::Float64, height::Float64) =
        (Makie.update_cam!(space(numbers), camera(numbers, $settings), Rect3d(x, y, z, width, depth, height), true); nothing)
end
const CAMERAS = [
    @eval $(Symbol(:camera_, name, :_, clipping))(numbers::Address) = $(Symbol(:update_cam_3d_, clipping))(numbers, $kind)
    for (name, kind) in pairs(PROJECTIONS) for clipping in CLIPPING
]
# The same for `center!(scene)`, which shows the box from `x`, `y` and `z` on with these widths, for example `center_perspective_adaptive`.
const CENTERS = [
    @eval $(Symbol(:center_, name, :_, clipping))(numbers::Address, x::Float64, y::Float64, z::Float64, width::Float64, depth::Float64, height::Float64) =
        $(Symbol(:center_cam_3d_, clipping))(numbers, $kind, x, y, z, width, depth, height)
    for (name, kind) in pairs(PROJECTIONS) for clipping in CLIPPING
]

# ## Turn, move and zoom
#
# `x` and `y` are a point in the scene, from its lower left corner, in the same units as its size. The settings come as 0 or 1.
# A turn has the place of the mouse too, for `circular_rotation`, whose three settings are `circle_x`, `circle_y` and `circle_z`.
function rotate(numbers::Address, x::Float64, y::Float64, z::Float64, mouse_x::Float64, mouse_y::Float64, has_fixed_axis::UInt32, is_around_lookat::UInt32,
        circle_x::UInt32, circle_y::UInt32, circle_z::UInt32, axes::Vararg{UInt32, 3})
    settings(center) = (; fixed_axis = Fixed(has_fixed_axis == 1), circular_rotation = Fixed((circle_x == 1, circle_y == 1, circle_z == 1)), rotation_center = center)
    turn(center) = Makie._rotate_cam!(space(numbers, Vec2d(mouse_x, mouse_y)), camera(numbers, settings(center), axis_keys(axes...)), Vec3d(x, y, z), true)
    is_around_lookat == 1 ? turn(Setting{:lookat}()) : turn(Setting{:eyeposition}())
    return nothing
end
function translate(numbers::Address, x::Float64, y::Float64, z::Float64, axes::Vararg{UInt32, 3})
    Makie._translate_cam!(space(numbers), camera(numbers, (;), axis_keys(axes...)), Vec3d(x, y, z))
    return nothing
end
function zoom(numbers::Address, step::Float64, x::Float64, y::Float64, is_perspective::UInt32, is_cad::UInt32)
    projectiontype = Fixed(is_perspective == 1 ? Makie.Perspective : Makie.Orthographic)
    Makie._zoom!(space(numbers, Vec2d(x, y)), camera(numbers, (; projectiontype)), step, is_cad == 1, true)
    return nothing
end
# The length in the data of one unit of the figure, at the point that the camera looks at.
function unit(numbers::Address, is_perspective::UInt32)
    projectiontype = Fixed(is_perspective == 1 ? Makie.Perspective : Makie.Orthographic)
    return Makie._compute_diff(1.0, projectiontype, camera(numbers, (;)), space(numbers))
end
translate_flat(numbers::Address, x::Float64, y::Float64) = move_limits!(flat(numbers), Vec2d(x, y))
zoom_flat(numbers::Address, x_step::Float64, y_step::Float64, x::Float64, y::Float64) = zoom_limits!(flat(numbers), Vec2d(x_step, y_step), Vec2d(x, y) ./ Place{Vec2d}(numbers, 4)[])

const MOVES = [
    (rotate, (Address, ntuple(Returns(Float64), 5)..., ntuple(Returns(UInt32), 8)...)), (translate, (Address, Float64, Float64, Float64, UInt32, UInt32, UInt32)),
    (zoom, (Address, Float64, Float64, Float64, UInt32, UInt32)), (unit, (Address, UInt32)),
    (translate_flat, (Address, Float64, Float64)), (zoom_flat, (Address, Float64, Float64, Float64, Float64)),
]

# How many numbers JavaScript makes room for.
camera_numbers() = UInt32(50)

const MAKIE_FUNCTIONS = [(camera_numbers, ()); (camera_flat, (Address,)); [(f, (Address,)) for f in CAMERAS]; [(f, (Address, ntuple(Returns(Float64), 6)...)) for f in CENTERS]; MOVES]

# ## What the compiler can't take from Makie and Julia

# An error of Julia ends the function with an error in JavaScript. So its message is never made.
@override @noinline Base.error(parts::Vararg{Any, N}) where {N} = end_program()
@override Base.string(parts::Vararg{Union{String, Float64}, N}) where {N} = ""
# The browser has a function for the length of a vector too: see `MATH` in `build.jl`.
@override LinearAlgebra.norm(v::Vec3d) = ccall("extern hypot", llvmcall, Float64, (Float64, Float64, Float64), v[1], v[2], v[3])
@override LinearAlgebra.normalize(v::Vec3d) = v / LinearAlgebra.norm(v)

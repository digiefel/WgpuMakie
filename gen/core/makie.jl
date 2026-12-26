# # Makie's camera in a web page
#
# A page can move the camera of a 3D scene without Julia: `scene.change({ eyeposition: [4, 0, 2] })`. The matrices that the viewer draws
# with then come from Makie's own function, `update_cam!(scene, camera)`. It works on a `Scene` and a `Camera3D`, which don't exist in a page. So
# this file gives it two types that look like them to the function, but whose values are numbers in the memory of the page:
#
#     place   0            3        6          9    10    11   12             16               18           34
#             eyeposition  lookat   upvector   fov  near  far  sphere         size of scene    projection   projectionview
#             └────────────────────────── the page writes these ───────────────────────────┘   └─ and reads these ───────┘
#
# A flat scene has a `Camera2D`, which knows only its limits. Makie's method for it reads these:
#
#     place   0      1       2     3      4
#             left   right   low   high   size of scene
#
# The method for these types has the code of Makie's method, taken from its source when `build.jl` runs. So it follows Makie when Makie changes.
using Makie
using Makie: Camera2D, Camera3D, Mat4d, Rect2d, Vec2d, Vec3d, Sphere

# One value in the memory of the page. It is read and written like an `Observable`. `Address` is a number of 64 bits, because the compiler would
# give a pointer the 32 bits of a page, and Julia's types have 64 for it.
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

struct PageCamera{Settings}
    settings::Settings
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
struct PageCamera2D
    area::Limits
    last_area::Unused
end

struct PageScene
    size::Place{Vec2d}
    camera::Matrices
end
Base.size(scene::PageScene) = Tuple(scene.size[])
Makie.widths(scene::PageScene) = scene.size[]
Makie.camera(scene::PageScene) = scene.camera

# Give `f` a method for these types with the code of the method that it has for `types`.
function copy_method!(f, types, new_types)
    path, line = functionloc(f, types)
    lines = readlines(path; keep = true)
    source = Meta.parse(join(lines[line:end]), 1)[1]
    signature = source.args[1]
    for (argument, type) in zip(signature.args[2:end], new_types)
        argument.args[2] = type
    end
    signature.args[1] = GlobalRef(parentmodule(f), nameof(f))
    return Core.eval(parentmodule(f), source)
end
copy_method!(Makie.update_cam!, (Scene, Camera3D), (PageScene, PageCamera))
copy_method!(Makie.update_cam!, (Scene, Camera2D), (PageScene, PageCamera2D))

matrices(numbers::Address) = Matrices(Place{Mat4d}(numbers, 18), Place{Mat4d}(numbers, 34))
function update_camera!(numbers::Address, settings)
    camera = PageCamera(settings, Place{Vec3d}(numbers, 0), Place{Vec3d}(numbers, 3), Place{Vec3d}(numbers, 6),
        Place{Float64}(numbers, 9), Place{Float64}(numbers, 10), Place{Float64}(numbers, 11), Place{Sphere{Float64}}(numbers, 12))
    Makie.update_cam!(PageScene(Place{Vec2d}(numbers, 16), matrices(numbers)), camera)
    return nothing
end
function camera_flat(numbers::Address)
    Makie.update_cam!(PageScene(Place{Vec2d}(numbers, 4), matrices(numbers)), PageCamera2D(Limits(numbers), Unused()))
    return nothing
end

# One function for each pair of settings that a camera can have, for example `camera_perspective_adaptive`.
const PROJECTIONS = (perspective = Makie.Perspective, orthographic = Makie.Orthographic)
const CLIPPING = (:static, :view_relative, :bbox_relative, :adaptive)
const CAMERAS = [
    let settings = (; projectiontype = Setting{kind}(), clipping_mode = Setting{clipping}())
        @eval $(Symbol(:camera_, name, :_, clipping))(numbers::Address) = update_camera!(numbers, $settings)
    end for (name, kind) in pairs(PROJECTIONS) for clipping in CLIPPING
]

# How many numbers a page makes room for.
camera_numbers() = UInt32(50)

const MAKIE_FUNCTIONS = [(camera_numbers, ()); (camera_flat, (Address,)); [(f, (Address,)) for f in CAMERAS]]

# ## What the compiler can't take from Makie and Julia

# An error of Julia ends the function with an error of the page. So its message is never made.
@override @noinline Base.error(parts::Vararg{Any, N}) where {N} = end_program()
@override Base.string(parts::Vararg{Union{String, Float64}, N}) where {N} = ""
@override @noinline Core.DomainError(value, message) = end_program()
# The tangent of an angle beyond a million needs numbers of 128 bits, which a page lacks. A field of view is smaller.
@override @noinline Base.Math.paynehanek(x::Float64) = end_program()

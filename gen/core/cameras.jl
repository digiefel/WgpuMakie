# # The cameras of a saved figure, in a browser
#
# JavaScript can move the camera of a scene without Julia: `scene.change({ eyeposition: [4, 0, 2] })`, or `scene.zoom(0.9)`. It writes the numbers of the
# camera into the memory of the core, and calls one of these functions, which reads them there and writes the result into the same memory. The functions of
# `src/camera.jl` calculate it.
#
#     place           0            3        6          9    10    11   12                 16              18           34
#     3D scene        eyeposition  lookat   upvector   fov  near  far  center and radius  size of scene   projection   projection * view
#
#     place           0      1      2    3     4                                                          18           34
#     flat scene      left   right  low  high  size of scene                                              projection   projection * view
#                     └──────────────────────── JavaScript writes these ──────────────────────────────┘   └─── `camera` writes these ───┘
#
# A move changes the numbers of the camera, and `web/figures.js` then asks `camera` or `camera_flat` for new matrices.
using LinearAlgebra: LinearAlgebra, cross, norm, normalize
using Makie: Makie, Mat4d, Rect2d, Rect3d, Vec2d, Vec3d
include(joinpath(ROOT, "src", "camera.jl"))

# An `Address` is a number and not a pointer, because pointers have 32 bits in WebAssembly, while Julia compiles this code for pointers of 64.
place(T, numbers::Address, at) = Ptr{T}((numbers + (8at) % Address) % UInt)
get_at(T, numbers, at) = unsafe_load(place(T, numbers, at))
put_at!(numbers, at, value::T) where {T} = (unsafe_store!(place(T, numbers, at), value); nothing)

# How many numbers JavaScript makes room for.
camera_numbers() = UInt32(50)
camera_at(numbers) = get_at(WebCamera, numbers, 0)
size_at(numbers) = get_at(Vec2d, numbers, 16)
function put_matrices!(numbers, (projection, view))
    put_at!(numbers, 18, projection)
    return put_at!(numbers, 34, projection * view)
end

# ## A 3D scene
#
# Yes and no come as 1 and 0. `x`, `y` and `z` of a turn and a move are those of `rotate_cam!` and `translate_cam!`. The places of the mouse count from the lower left
# corner of the scene, in the same units as its size.
camera(numbers::Address, is_perspective::UInt32, clipping::UInt32) = put_matrices!(numbers, matrices(camera_at(numbers), size_at(numbers), is_perspective == 1, clipping))
# Show the box from `x`, `y` and `z` on with these widths, as `center!(scene)` does.
center(numbers::Address, is_perspective::UInt32, clipping::UInt32, x::Float64, y::Float64, z::Float64, width::Float64, depth::Float64, height::Float64) =
    put_at!(numbers, 0, center(camera_at(numbers), Rect3d(x, y, z, width, depth, height), is_perspective == 1, clipping))
function rotate(numbers::Address, x::Float64, y::Float64, z::Float64, mouse_x::Float64, mouse_y::Float64, has_fixed_axis::UInt32, is_around_lookat::UInt32,
        circle_x::UInt32, circle_y::UInt32, circle_z::UInt32, only_x::UInt32, only_y::UInt32, only_z::UInt32)
    only, circles, size = (only_x == 1, only_y == 1, only_z == 1), (circle_x == 1, circle_y == 1, circle_z == 1), size_at(numbers)
    flip = (mouse_x < size[1] / 2 ? 1.0 : -1.0, mouse_y < size[2] / 2 ? 1.0 : -1.0)
    return put_at!(numbers, 0, rotate_cam(camera_at(numbers), (x, y, z), only, has_fixed_axis == 1, is_around_lookat == 1, circles, flip))
end
translate(numbers::Address, x::Float64, y::Float64, z::Float64, only_x::UInt32, only_y::UInt32, only_z::UInt32) =
    put_at!(numbers, 0, translate_cam(camera_at(numbers), (x, y, z), (only_x == 1, only_y == 1, only_z == 1)))
zoom(numbers::Address, step::Float64, x::Float64, y::Float64, is_perspective::UInt32, is_cad::UInt32) =
    put_at!(numbers, 0, zoom(camera_at(numbers), step, Vec2d(x, y), size_at(numbers), is_perspective == 1, is_cad == 1))
# The length in the data of one unit of the figure, at the point that the camera looks at.
unit(numbers::Address, is_perspective::UInt32) = 2half_height(camera_at(numbers), is_perspective == 1) / size_at(numbers)[2]

# ## A flat scene
function area_at(numbers)
    left, right, low, high = get_at(NTuple{4, Float64}, numbers, 0)
    return Rect2d(left, low, right - left, high - low)
end
function put_area!(numbers, area)
    (left, low), (right, high) = extrema(area)
    return put_at!(numbers, 0, (left, right, low, high))
end
camera_flat(numbers::Address) = put_matrices!(numbers, matrices(area_at(numbers)))
translate_flat(numbers::Address, x::Float64, y::Float64) = put_area!(numbers, translate_cam(area_at(numbers), Vec2d(x, y)))
zoom_flat(numbers::Address, x_step::Float64, y_step::Float64, x::Float64, y::Float64) =
    put_area!(numbers, zoom(area_at(numbers), Vec2d(x_step, y_step), Vec2d(x, y) ./ get_at(Vec2d, numbers, 4)))

const CAMERA_FUNCTIONS = [
    (camera_numbers, ()), (camera, (Address, UInt32, UInt32)), (center, (Address, UInt32, UInt32, ntuple(Returns(Float64), 6)...)),
    (rotate, (Address, ntuple(Returns(Float64), 5)..., ntuple(Returns(UInt32), 8)...)), (translate, (Address, Float64, Float64, Float64, UInt32, UInt32, UInt32)),
    (zoom, (Address, Float64, Float64, Float64, UInt32, UInt32)), (unit, (Address, UInt32)),
    (camera_flat, (Address,)), (translate_flat, (Address, Float64, Float64)), (zoom_flat, (Address, Float64, Float64, Float64, Float64)),
]

# ## What the compiler can't take from Makie and Julia

# An error of Julia ends the function with an error in JavaScript. So its message is never made.
@override @noinline Base.error(parts::Vararg{Any, N}) where {N} = end_program()
@override Base.string(parts::Vararg{Union{String, Float64}, N}) where {N} = ""
# The browser has a function for the length of a vector too: see `MATH` in `build.jl`.
@override LinearAlgebra.norm(v::Vec3d) = ccall("extern hypot", llvmcall, Float64, (Float64, Float64, Float64), v[1], v[2], v[3])
@override LinearAlgebra.normalize(v::Vec3d) = v / LinearAlgebra.norm(v)

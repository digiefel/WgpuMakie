# # Move and zoom cameras
#
# ## A flat scene
#
# Makie turns, moves and zooms the camera of a 3D scene with `rotate_cam!`, `translate_cam!` and `zoom!`. A flat scene with `cam2d!` moves only
# with the mouse, so these methods give it the last two, with the same arguments.
#
# TODO: These methods belong in Makie, beside those for `Camera3D`.

"""
    translate_cam!(scene, camera::Camera2D, by)

Move the camera of a flat scene by `by[1]` to the right and `by[2]` up, in the units of the data. `translate_cam!(scene, by)` does the same.
"""
function Makie.translate_cam!(scene, camera::Makie.Camera2D, by::Makie.VecTypes)
    camera.area[] = translate_cam(camera.area[], by)
    Makie.update_cam!(scene, camera)
    return nothing
end

"""
    zoom!(scene, camera::Camera2D, step, cad = false, at_mouse = false)

Show `step` times as much of the data: 0.5 zooms in, 2 zooms out. `step` can also have a number for each direction, so that `Vec2d(0.5, 1)`
stretches x and leaves y as it is. The middle of the scene stays where it is, or the point under the
mouse with `at_mouse = true`. `cad` has no effect in a flat scene. `zoom!(scene, step)` does the same around the middle.
"""
function Makie.zoom!(scene, camera::Makie.Camera2D, step, cad = false, at_mouse = false)
    camera.area[] = zoom(camera.area[], step, at_mouse ? Makie.mouseposition_px(scene) ./ Makie.widths(Makie.viewport(scene)[]) : Vec2d(0.5))
    Makie.update_cam!(scene, camera)
    return nothing
end

translate_cam(area::Rect2d, by) = Rect2d(minimum(area) + Vec2d(by[1], by[2]), Makie.widths(area))
# `still` is the point that stays where it is: (0, 0) is the lower left corner of the scene, and (1, 1) the upper right one.
function zoom(area::Rect2d, step, still)
    size = step .* Makie.widths(area)
    return Rect2d(minimum(area) + still .* (Makie.widths(area) - size), size)
end
# The projection and the view of a flat scene that shows `area`.
function matrices(area::Rect2d)
    width, height = Makie.widths(area) ./ 2
    return Makie.orthographicprojection(-width, width, -height, height, -10_000.0, 10_000.0), Makie.translationmatrix(Vec3d(-(minimum(area) + Makie.widths(area) ./ 2)..., 0))
end

# ## A 3D scene in a saved figure
#
# A saved figure moves without Julia, so it can't call Makie's functions for a `Camera3D`. These do the same with plain numbers. They have the same names,
# but without the `!`, because they return a new camera. `gen/core/cameras.jl` compiles them for the browser, and `test/camera.jl` compares them with Makie's.
#
#       upvector ▲     ▲ up
#                 ╲    │
#                  ╲   │
#     back ◀──────── eyeposition ────────────▶ lookat        `right` points out of this drawing.

"The camera of a 3D scene in a saved figure, with the values of a `Camera3D`. `center` and `radius` are a sphere around the data."
struct WebCamera
    eyeposition::Vec3d
    lookat::Vec3d
    upvector::Vec3d
    fov::Float64
    near::Float64
    far::Float64
    center::Vec3d
    radius::Float64
end
WebCamera(camera::WebCamera; eyeposition = camera.eyeposition, lookat = camera.lookat, upvector = camera.upvector, near = camera.near, far = camera.far, center = camera.center,
    radius = camera.radius) = WebCamera(eyeposition, lookat, upvector, camera.fov, near, far, center, radius)

# Makie's settings of `clipping_mode`. They say what `near` and `far` are multiples of. JavaScript gives the place of one in this list.
const CLIPPING = (:static, :view_relative, :bbox_relative, :adaptive)
const STATIC, VIEW_RELATIVE, BBOX_RELATIVE, ADAPTIVE = 1:4

distance(camera::WebCamera) = norm(camera.eyeposition - camera.lookat)
# The directions of the camera: to the right, up and back, each of length 1.
function directions(camera::WebCamera)
    back = normalize(camera.eyeposition - camera.lookat)
    right = normalize(cross(camera.upvector, back))
    return right, normalize(cross(back, right)), back
end
# Half the height that the camera shows at the point that it looks at.
half_height(camera::WebCamera, is_perspective) = is_perspective ? distance(camera) * tand(camera.fov / 2) : distance(camera)

# The projection and the view of a scene of this `size`.
function matrices(camera::WebCamera, size, is_perspective, clipping)
    (; near, far, radius) = camera
    aspect = size[1] / size[2]
    if clipping == VIEW_RELATIVE
        near, far = distance(camera) .* (near, far)
    elseif clipping == BBOX_RELATIVE
        to_center = norm(camera.eyeposition - camera.center)
        near, far = max(distance(camera) * near, to_center - radius), (to_center + radius) * far
    elseif clipping == ADAPTIVE
        near, far = distance(camera) * near, max(radius / tand(camera.fov / 2), distance(camera)) * far
    end
    height = distance(camera)
    projection = is_perspective ? Makie.perspectiveprojection(camera.fov, aspect, near, far) :
        Makie.orthographicprojection(-height * aspect, height * aspect, -height, height, near, far)
    return projection, Makie.lookat(camera.eyeposition, camera.lookat, camera.upvector)
end

# Move the camera by `by`: to the right, up and back. `only` says which of the axes x, y and z the user holds the key of. With one of them, the camera moves
# only along these.
function translate_cam(camera::WebCamera, by, only)
    right, up, back = directions(camera)
    step = by[1] * right + by[2] * up + by[3] * back
    any(only) && (step = Vec3d(only) .* step)
    return WebCamera(camera; eyeposition = camera.eyeposition + step, lookat = camera.lookat + step)
end

# Turn the camera by `angles`: up and down, to the sides, and around the direction of view. With `has_fixed_axis`, it turns to the sides around the z axis of the data.
# It turns around the point that it looks at, or else around itself. With the key of one axis in `only`, it turns around this axis alone. `circles` says for which axes the
# user then turns the scene by moving the mouse in a circle, and `flip` has 1 or -1 for each side of the middle of the scene where the mouse can be.
function rotate_cam(camera::WebCamera, angles, only, has_fixed_axis, is_around_lookat, circles, flip)
    view, up = camera.lookat - camera.eyeposition, camera.upvector
    right = cross(view, up)
    rotation = if count(only) == 1 && any(only .& circles)
        axis = Vec3d(only) .* Vec3d(sign(right[1]), view[2], sign(up[3]))
        angle = flip[1] * angles[1] + flip[2] * angles[2]
        Makie.qrotation(axis, only[3] ? angle : -angle)
    else
        sides = has_fixed_axis ? Vec3d(0, 0, up[3] < 0 ? -1 : 1) : up
        turn = Makie.qrotation(sides, angles[2]) * Makie.qrotation(right, angles[1]) * Makie.qrotation(-view, angles[3])
        count(only) == 1 ? Makie.Quaternion(turn.data .* (only..., true)) : turn
    end
    view = rotation * view
    return is_around_lookat ? WebCamera(camera; upvector = rotation * up, eyeposition = camera.lookat - view) :
        WebCamera(camera; upvector = rotation * up, lookat = camera.eyeposition + view)
end

# Show `step` times as much. `at` is a point of the scene, in the units of its `size`, which stays where it is. With `is_cad`, the camera turns toward it.
function zoom(camera::WebCamera, step, at, size, is_perspective, is_cad)
    right, up, back = directions(camera)
    from_middle = 2at - size
    if is_cad
        x, y = from_middle ./ size .* (0.1 * sign(1 - step) * distance(camera))
        return WebCamera(camera; eyeposition = camera.lookat + step * distance(camera) * back + x * right + y * up)
    end
    x, y = from_middle ./ size[2] .* ((1 - step) * half_height(camera, is_perspective))
    lookat = camera.lookat + x * right + y * up
    return WebCamera(camera; lookat, eyeposition = lookat + step * distance(camera) * back)
end

# Show a box from the same side. Without a size, it has no data, and the camera stays.
function center(camera::WebCamera, box::Rect3d, is_perspective, clipping)
    radius, center = norm(Makie.widths(box)) / 2, minimum(box) + Makie.widths(box) ./ 2
    radius > 0 || return camera
    _, up, back = directions(camera)
    distance = is_perspective ? radius / tand(camera.fov / 2) : radius
    near, far = clipping == STATIC ? (0.1distance, 2distance) : clipping == ADAPTIVE ? (0.1, 2.0) : (camera.near, camera.far)
    return WebCamera(camera; eyeposition = center + distance * back, lookat = center, upvector = up, near, far, center, radius)
end

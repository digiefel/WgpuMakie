# # Move and zoom a flat scene
#
# Makie turns, moves and zooms the camera of a 3D scene with `rotate_cam!`, `translate_cam!` and `zoom!`. A flat scene with `cam2d!` moves only
# with the mouse, so these methods give it the last two, with the same arguments. A saved figure has all of them in JavaScript, compiled from the
# same code: see `gen/core/makie.jl`.
#
# TODO: These methods belong in Makie, beside those for `Camera3D`.

"""
    translate_cam!(scene, camera::Camera2D, by)

Move the camera of a flat scene by `by[1]` to the right and `by[2]` up, in the units of the data. `translate_cam!(scene, by)` does the same.
"""
function Makie.translate_cam!(scene, camera::Makie.Camera2D, by::Makie.VecTypes)
    move_limits!(camera, by)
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
    zoom_limits!(camera, step, at_mouse ? Makie.mouseposition_px(scene) ./ Makie.widths(Makie.viewport(scene)[]) : Vec2d(0.5))
    Makie.update_cam!(scene, camera)
    return nothing
end

function move_limits!(camera, by)
    area = camera.area[]
    camera.area[] = Rect2d(minimum(area) + Vec2d(by[1], by[2]), Makie.widths(area))
    return
end
# `still` is the point that stays where it is: (0, 0) is the lower left corner of the scene, and (1, 1) the upper right one.
function zoom_limits!(camera, step, still)
    area = camera.area[]
    size = step .* Makie.widths(area)
    camera.area[] = Rect2d(minimum(area) + still .* (Makie.widths(area) - size), size)
    return
end

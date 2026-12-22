# An area whose contents the user scrolls. The contents keep their places in a scene of their own, and
# the viewer moves this scene, so that a step of the mouse wheel sends one number instead of all the
# plots. Here, the user has scrolled down by 100 points:
#
#     contents, 2048 points high           window, 760 points high
#     ┌──────────────────┐ y = 2048
#     │ first card       │
#     │                  │ y = 1948 ────▶ ┌──────────────────┐ y = 760
#     │ second card      │                │ second card      │
#     │                  │                │                  │
#     │                  │ y = 1188 ────▶ └──────────────────┘ y = 0
#     │ (empty)          │
#     └──────────────────┘ y = 0          offset = 760 - 2048 + 100 = -1188

# Makie keeps this as the camera of the scene of the contents: how far the viewer moves the scene, and
# the scenes inside it, to the right and up.
struct ScrollCamera <: Makie.AbstractCamera
    offset::Observable{Vec2f}
end
Makie.get_space(::ScrollCamera) = :pixel

scene_offset(scene::Scene) = scene_offset(Makie.cameracontrols(scene))
scene_offset(camera::ScrollCamera) = camera.offset[]
scene_offset(camera) = Vec2f(0)

"""
    ScrollArea(parent::Scene; step = 30)

An area of the size of `parent`, with contents that the user scrolls up and down. They show only
inside the area. Make the blocks and
the plots of the contents in `area.scene`, from its top edge down, then give their height to
[`content_height!`](@ref). Scrolling moves the contents without drawing them again. `step` is how
many points one step of the mouse wheel moves them.
"""
struct ScrollArea
    parent::Scene
    moved::Scene
    scene::Scene
    offset::Observable{Vec2f}
    "How far the user has scrolled down, in points."
    scrolled::Base.RefValue{Float32}
    height::Base.RefValue{Float32}
end

function ScrollArea(parent::Scene; step = 30)
    from = Makie.events(parent)
    mouse = Observable(from.mouseposition[])
    ## The contents get the events of the window, with the pointer at its place among them.
    events = Makie.Events((name === :mouseposition ? mouse : getfield(from, name) for name in fieldnames(Makie.Events))...)
    ## Makie makes blocks only in a scene with its own pixel camera, so the contents are in a scene
    ## inside the one that moves.
    moved = Scene(parent; events, viewport = Observable(parent.viewport[]; ignore_equal_values = true), camera = Makie.campixel!)
    offset = Observable(Vec2f(0); ignore_equal_values = true)
    Makie.cameracontrols!(moved, ScrollCamera(offset))
    scene = Scene(moved; camera = Makie.campixel!)
    area = ScrollArea(parent, moved, scene, offset, Ref(0.0f0), Ref(0.0f0))
    ## Outside the area, the contents see the pointer just beside them, unless the user drags it there.
    function follow()
        position, window = Vec2(from.mouseposition[]), parent.viewport[]
        inside = position in window || !isempty(from.mousebuttonstate)
        mouse.val = Tuple((inside ? position : minimum(window) .- 1.0) .- offset[])
        return Consume(notify(mouse))
    end
    on(_ -> follow(), scene, from.mouseposition; priority = 100)
    on(_ -> (follow(); nothing), scene, offset)
    on(_ -> place!(area), scene, parent.viewport)
    on(scene, from.scroll) do (_, y)
        Vec2(from.mouseposition[]) in parent.viewport[] || return Consume(false)
        scroll!(area, area.scrolled[] - step * y)
        return Consume(true)
    end
    place!(area)
    return area
end

"""
    content_height!(area::ScrollArea, height)

Say how high the contents are, in points, which is how far the user can scroll.
"""
content_height!(area::ScrollArea, height) = (area.height[] = height; place!(area))

"Scroll so that `y` points of the contents are above the window, or as far as the contents go."
scroll!(area::ScrollArea, y) = (area.scrolled[] = y; place!(area))

"The part of the contents that the window shows, in the coordinates of `area.scene`."
visible_area(area::ScrollArea) = (window = area.parent.viewport[]; Rect2f(minimum(window) .- area.offset[], widths(window)))

# The scene of the contents grows in steps of this many points. The contents hang from its top edge, so
# each growth moves all of them.
const SCROLL_ROOM = 2048

function place!(area::ScrollArea)
    window = area.parent.viewport[]
    width, height = widths(window)
    area.scrolled[] = clamp(area.scrolled[], 0, max(area.height[] - height, 0))
    room = SCROLL_ROOM * cld(max(ceil(Int, area.height[]), height, 1), SCROLL_ROOM)
    area.moved.viewport[] = Rect2i(minimum(window), Vec2i(width, room))
    area.offset[] = Vec2f(0, height - room + area.scrolled[])
    return
end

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

# Makie keeps this as the camera of the scene of the contents. `offset` is how far the viewer moves the
# scene, and the scenes inside it, to the right and up.
#
# The viewer moves the scene as the user scrolls and tells Julia afterwards, so Julia's `scrolled` can
# be older. An update of the scene leaves it where the viewer has it, unless the program has scrolled it
# and raised `version` since.
mutable struct ScrollCamera <: Makie.AbstractCamera
    const offset::Observable{Vec2f}
    # How many points one step of the mouse wheel scrolls.
    const step::Float32
    # How far the contents are scrolled down, and how far they can be, in points.
    scrolled::Float32
    length::Float32
    version::UInt32
    # The blocks among the contents that take the scroll now, such as an open list.
    const takers::Set{Any}
    visible::Bool
    # Tells the viewer when the program changes one of these.
    const changed::Observable{Nothing}
end
Makie.get_space(::ScrollCamera) = :pixel

# What the viewer needs to know to scroll the scene, or `nothing` for a scene that the user can't scroll.
scroll_state(scene::Scene) = scroll_state(Makie.cameracontrols(scene))
scroll_state(_) = nothing
scroll_state(camera::ScrollCamera) = Dict{String, Any}("scrolled" => camera.scrolled, "length" => camera.length,
    "step" => camera.step, "version" => camera.version, "held" => !isempty(camera.takers) || !camera.visible)

scene_offset(scene::Scene) = scene_offset(Makie.cameracontrols(scene))
scene_offset(camera::ScrollCamera) = camera.offset[]
scene_offset(camera) = Vec2f(0)

"""
    ScrollArea(parent::Scene; step = 30)

An area of the size of `parent`, with contents that the user scrolls up and down. They show only
inside the area. Make the blocks and the plots of the contents in `area.scene`, from its top edge
down, then give their height to [`content_height!`](@ref). This scene is larger than the area, whose
size is that of `parent`.

The viewer moves the contents without waiting for Julia, and draws none of them again. With a
touchpad, they keep moving for a while after a flick, and spring back when the user pulls them past
their end. One step of a mouse wheel moves them by `step` points.
"""
struct ScrollArea
    parent::Scene
    moved::Scene
    scene::Scene
    camera::ScrollCamera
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
    camera = ScrollCamera(offset, step, 0, 0, 0, Set{Any}(), true, Observable(nothing))
    Makie.cameracontrols!(moved, camera)
    scene = Scene(moved; camera = Makie.campixel!)
    area = ScrollArea(parent, moved, scene, camera, Ref(0.0f0))
    ## Outside the area, the contents see the pointer just beside them, unless the user drags it there.
    function follow()
        position, window = Vec2(from.mouseposition[]), parent.viewport[]
        inside = camera.visible && (position in window || !isempty(from.mousebuttonstate))
        found = Tuple((inside ? position : minimum(window) .- 1.0) .- offset[])
        camera.visible || found != mouse[] || return Consume(false)
        mouse.val = found
        return Consume(notify(mouse))
    end
    on(_ -> follow(), scene, from.mouseposition; priority = 100)
    on(_ -> (follow(); nothing), scene, offset)
    on(_ -> place!(area), scene, parent.viewport)
    ## The viewer scrolls the area without this, except for a scroll that a program makes.
    on(scene, from.scroll) do (_, y)
        Vec2(from.mouseposition[]) in parent.viewport[] || return Consume(false)
        scroll!(area, camera.scrolled - step * y)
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
scroll!(area::ScrollArea, y) = (area.camera.version += 1; place!(area, y))

"The part of the contents that the window shows, in the coordinates of `area.scene`."
visible_area(area::ScrollArea) = (window = area.parent.viewport[]; Rect2f(minimum(window) .- area.camera.offset[], widths(window)))

# The scene of the contents grows in steps of this many points in both directions. When it grows, Makie
# sends all the contents to the viewer again, so most changes of the window or of the contents must
# leave its size alone.
const SCROLL_ROOM = 2048
scroll_room(size) = SCROLL_ROOM * cld(max(ceil(Int, size), 1), SCROLL_ROOM)

function place!(area::ScrollArea, scrolled = area.camera.scrolled)
    camera, window = area.camera, area.parent.viewport[]
    width, height = widths(window)
    camera.length = max(area.height[] - height, 0)
    scrolled = clamp(scrolled, 0, camera.length)
    scrolled == camera.scrolled || (camera.version += 1; camera.scrolled = scrolled)
    room = scroll_room(max(area.height[], height))
    area.moved.viewport[] = Rect2i(minimum(window), Vec2i(scroll_room(width), room))
    camera.offset[] = Vec2f(camera.visible ? 0 : HIDDEN_OFFSET, height - room + scrolled)
    notify(camera.changed)
    return
end

# A hidden area lies this many points to the right of its place, outside every window.
const HIDDEN_OFFSET = 1 << 20

"""
    set_visible!(area::ScrollArea, visible::Bool)

Hide the contents of the area, or show them again. This takes no longer for many contents than for few,
because the viewer draws none of them again. The pointer finds none of the contents while they are hidden.
"""
function set_visible!(area::ScrollArea, visible::Bool)
    area.camera.visible == visible && return
    area.camera.visible = visible
    place!(area)
    return
end

# The user has scrolled the scene in the viewer, by a scroll that began at the given version.
function scrolled!(camera::ScrollCamera, scrolled, version)
    version == camera.version || return
    moved = scrolled - camera.scrolled
    camera.scrolled = scrolled
    camera.offset[] += Vec2f(0, moved)
    return
end
scrolled!(camera, scrolled, version) = nothing

"""
    take_scroll!(area::ScrollArea, block, takes::Bool)

Say whether `block`, one of the contents, takes the mouse wheel. While one does, such as an open list,
the area stays where it is and the events of the wheel go to the listeners of its scene.
"""
function take_scroll!(area::ScrollArea, block, takes::Bool)
    takers = area.camera.takers
    takes == (block in takers) && return
    takes ? push!(takers, block) : delete!(takers, block)
    notify(area.camera.changed)
    return
end

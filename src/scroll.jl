# What a scroll over an axis does, as `ScreenConfig(scroll = ...)` chooses: `:zoom` keeps Makie's
# `ScrollZoom`, and `:pan` puts a `ScrollPan` in its place.

# How far the content moves for one step of a scroll, in units of the figure: a notch of a mouse
# wheel, or 40 pixels of a touchpad. The viewer counts steps the same way.
const PIXELS_PER_SCROLL_STEP = 40.0

# Moves the limits of an axis in the direction of a scroll, as a drag with the pan button does. A
# scroll with Ctrl or Cmd held zooms with `zoom`, the `ScrollZoom` that it replaces; the viewer sends
# a pinch on a touchpad as such a scroll. Holding x or y limits the move to that direction, by the
# keys `xpankey` and `ypankey` of the axis.
struct ScrollPan
    zoom::Makie.ScrollZoom
end

const _ZOOM_KEYS = Makie.Keyboard.left_control | Makie.Keyboard.right_control |
    Makie.Keyboard.left_super | Makie.Keyboard.right_super

function Makie.process_interaction(s::ScrollPan, event::Makie.ScrollEvent, ax::Makie.Axis)
    scene = ax.scene
    Makie.ispressed(scene, _ZOOM_KEYS) && return Makie.process_interaction(s.zoom, event, ax)
    (event.x == 0 && event.y == 0) && return Makie.Consume(true)
    is_kept = (Makie.ispressed(scene, ax.ypankey[]), Makie.ispressed(scene, ax.xpankey[]))
    ## A positive step moves the content right and down; Makie's y points up.
    shift = PIXELS_PER_SCROLL_STEP .* Vec2d(event.x, -event.y)
    return shift_axis!(ax, ifelse.(is_kept, 0.0, shift), s.zoom.ticklabelspace_reset)
end

# Move the contents of an axis by so many units of the figure to the right and up.
function shift_axis!(ax::Makie.Axis, shift, reset)
    shift = ifelse.(Vec(ax.xpanlock[], ax.ypanlock[]), 0.0, shift)
    return change_limits!(ax, reset) do limits, turned
        Rect2d(minimum(limits) .- turned .* shift ./ widths(Makie.viewport(ax.scene)[]) .* widths(limits), widths(limits))
    end
end
# Show `step` times the width and the height of what the axis shows. The point `still` stays where it is, from (0, 0) at the lower left corner to (1, 1).
function zoom_axis!(ax::Makie.Axis, step, still, reset)
    step = ifelse.(Vec(ax.xzoomlock[], ax.yzoomlock[]), 1.0, step)
    return change_limits!(ax, reset) do limits, turned
        size = step .* widths(limits)
        Rect2d(minimum(limits) .+ ifelse.(turned .< 0, 1 .- still, still) .* (widths(limits) .- size), size)
    end
end
# `change` gets the limits where the scale of the axis places them, such as 0 to 3 for 1 to 1000 with `log10`, and -1 for a reversed direction, else 1.
function change_limits!(change, ax::Makie.Axis, reset)
    transform = (ax.xscale[], ax.yscale[])
    changed = change(Makie.apply_transform(transform, ax.targetlimits[]), Vec2d(ax.xreversed[] ? -1 : 1, ax.yreversed[] ? -1 : 1))
    Makie.freeze_ticklabelspace_until_idle!(ax, reset)
    limits = Makie.apply_transform(Makie.inverse_transform(transform), changed)
    Makie._axis_limits_are_valid(ax, limits) && (ax.targetlimits[] = limits)
    return Makie.Consume(true)
end

# Give `ax` the scroll interaction for the setting `scroll`, keeping whether it is active. An
# interaction that the user put in place of Makie's `ScrollZoom` stays.
function _set_scroll!(ax::Makie.Axis, scroll::Val)
    haskey(ax.interactions, :scrollzoom) || return nothing
    active, interaction = ax.interactions[:scrollzoom]
    ax.interactions[:scrollzoom] = (active, _scroll_interaction(scroll, interaction))
    return nothing
end

_scroll_interaction(::Val{:zoom}, s::ScrollPan) = s.zoom
_scroll_interaction(::Val{:pan}, s::Makie.ScrollZoom) = ScrollPan(s)
_scroll_interaction(::Val, interaction) = interaction

# ## Fingers on a touchscreen
#
# The browser moves an axis at once and tells Julia by how much. Makie then does the same with its interactions `:dragpan` and `:scrollzoom`. So an axis
# without them stays still, and Grafico's panels, which wrap them, zoom all their axes together.

struct FingerShift
    by::Vec2d
end
struct FingerZoom
    step::Vec2d
    still::Vec2d
end
Makie.process_interaction(pan::Makie.DragPan, event::FingerShift, ax::Makie.Axis) = shift_axis!(ax, event.by, pan.ticklabelspace_reset)
Makie.process_interaction(zoom::Makie.ScrollZoom, event::FingerZoom, ax::Makie.Axis) = zoom_axis!(ax, event.step, event.still, zoom.ticklabelspace_reset)
Makie.process_interaction(scroll::ScrollPan, event::FingerZoom, ax::Makie.Axis) = Makie.process_interaction(scroll.zoom, event, ax)

# Which axes the browser can move by itself: for each, whether it can shift in x and in y, and zoom in x and in y. The number is 0 if not, and the same for
# linked axes, which move together.
function find_movable!(description, figure)
    empty!(description.movable)
    axes = filter(block -> block isa Makie.Axis, figure.content)
    group(ax, links) = UInt32(minimum(other -> something(findfirst(==(other), axes), length(axes) + 1), [ax; links]))
    for ax in axes
        does(name) = haskey(ax.interactions, name) && ax.interactions[name][1]
        x, y = group(ax, ax.xaxislinks), group(ax, ax.yaxislinks)
        allowed = (does(:dragpan) && !ax.xpanlock[], does(:dragpan) && !ax.ypanlock[], does(:scrollzoom) && !ax.xzoomlock[], does(:scrollzoom) && !ax.yzoomlock[])
        any(allowed) && (description.movable[objectid(ax.scene)] = ifelse.(allowed, (x, y, x, y), UInt32(0)))
    end
    return
end

# ## Contents that scroll
#
# A scene whose contents scroll has a camera with the fields `scroll_offset`, which says how far they are moved, and `scroll_limits`, such as the scene of a
# `ScrollArea` of Grafico. `scroll_limits()` gives what the browser needs to scroll them at once under a finger, before Julia does, or `nothing` while they
# must not scroll:
#
# - `up` and `down`: how far the contents can still move
# - `coast_time`: after the finger lifts, the contents move on, and lose 63 % of their speed in this many seconds
# - `drags`: the places in the figure where a control takes the drag of a finger, such as a handle
function find_scrolls!(scrolls, scene::Scene)
    camera = Makie.cameracontrols(scene)
    if hasproperty(camera, :scroll_limits)
        limits = camera.scroll_limits()
        isnothing(limits) || (scrolls[objectid(scene)] = Float32[limits.up; limits.down; limits.coast_time; reduce(vcat, [[minimum(place)...; widths(place)...] for place in limits.drags]; init = Float32[])])
    end
    foreach(child -> find_scrolls!(scrolls, child), scene.children)
    return scrolls
end

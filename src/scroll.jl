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
    viewport = Makie.viewport(scene)[]
    ## A positive step moves the content right and down; Makie's y points up.
    moved = PIXELS_PER_SCROLL_STEP .* (event.x, -event.y) ./ Tuple(widths(viewport))
    flip = (ax.xreversed[] ? -1 : 1, ax.yreversed[] ? -1 : 1)
    transform = (ax.xscale[], ax.yscale[])
    limits = Makie.apply_transform(transform, ax.targetlimits[])
    x, y = limits.origin .- flip .* moved .* widths(limits)
    if ax.xpanlock[] || Makie.ispressed(scene, ax.ypankey[])
        x = limits.origin[1]
    end
    if ax.ypanlock[] || Makie.ispressed(scene, ax.xpankey[])
        y = limits.origin[2]
    end
    Makie.freeze_ticklabelspace_until_idle!(ax, s.zoom.ticklabelspace_reset)
    moved_limits = Makie.Rectd(Makie.Vec2(x, y), widths(limits))
    new_limits = Makie.apply_transform(Makie.inverse_transform(transform), moved_limits)
    Makie._axis_limits_are_valid(ax, new_limits) && (ax.targetlimits[] = new_limits)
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

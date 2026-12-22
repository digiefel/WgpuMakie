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
struct ScrollCamera <: Makie.AbstractCamera
    offset::Observable{Vec2f}
end
Makie.get_space(::ScrollCamera) = :pixel

scene_offset(scene::Scene) = scene_offset(Makie.cameracontrols(scene))
scene_offset(camera::ScrollCamera) = camera.offset[]
scene_offset(camera) = Vec2f(0)

# ## The motion of the contents
#
# How the contents move depends on the device that scrolls:
#
#     mouse wheel                       touchpad
#          │ one step                        │ points
#          ▼                                 ▼
#     ┌─────────┐                      ┌───────────┐ lifted past the end    ┌────────┐
#     │ Gliding │ rests where the      │ Following │───────────────────────▶│ Spring │ rests at
#     │         │ steps add up to      │           │                        │        │ the end
#     └─────────┘                      └─────┬─────┘                        └────────┘
#                                            │ lifted while it moves             ▲
#                                            ▼                                   │ reaches the end
#                                      ┌───────────┐                             │
#                                      │ Coasting  │─────────────────────────────┘
#                                      └───────────┘ slows down until it rests
#
# macOS sends the movement after the fingers lift as more scroll events. Elsewhere, `Coasting` computes
# it. The times are in seconds, the speeds in points per second, and both are positive toward the end
# of the contents.
abstract type Motion end

# `caught` tells that the contents rest because the spring brought them back to their end.
struct Resting <: Motion
    caught::Bool
end
struct Gliding <: Motion
    target::Float64
end
# `pulled` is where the contents would be if they had no end. Past the end, they follow the fingers less
# and less.
struct Following <: Motion
    pulled::Float64
end
# `system` tells that macOS sends the movement.
struct Coasting <: Motion
    system::Bool
end
# The contents were past `stop` by `past`, and had the given speed, when the spring took them at `since`.
struct Spring <: Motion
    stop::Float64
    past::Float64
    speed::Float64
    since::Float64
end

# The time in which the contents cover 63 % of the way that a mouse wheel moves them.
const GLIDE_TIME = 0.05
# The time in which contents that coast lose 63 % of their speed.
const COAST_TIME = 0.325
# The stiffness of the spring, in 1/s. The contents are back after about 4 / SPRING_STIFFNESS seconds.
const SPRING_STIFFNESS = 14.0
# The time over which the speed of the fingers is measured.
const SPEED_TIME = 0.04
# The speed of the fingers above which the contents move on without them.
const COAST_SPEED = 50.0
# macOS sends the movement after the fingers lift within this time. Fingers take longer to return.
const LIFT_TIME = 0.06
# The time between two steps of a motion that Julia computes.
const FRAME_TIME = 1 / 120

"""
    ScrollArea(parent::Scene; step = 30)

An area of the size of `parent`, with contents that the user scrolls up and down. They show only
inside the area. Make the blocks and the plots of the contents in `area.scene`, from its top edge
down, then give their height to [`content_height!`](@ref). This scene is larger than the area, whose
size is that of `parent`.

A scroll moves the contents without drawing them again. With a touchpad, they keep moving for a while
after a flick, and spring back when the user pulls them past their end. One step of a mouse wheel moves
them by `step` points.
"""
mutable struct ScrollArea
    const parent::Scene
    const moved::Scene
    const scene::Scene
    const camera::ScrollCamera
    const step::Float64
    height::Float32
    # How far down the contents are scrolled, in points. Below 0 or above the end while they spring back.
    scrolled::Float64
    visible::Bool
    motion::Motion
    # The speed of the fingers, and the time of the last scroll or step of the motion.
    speed::Float64
    at::Float64
    # Whether a task moves the contents now.
    animated::Bool
    # Whether the system sends the movement after the fingers lift.
    system_coasts::Bool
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
    camera = ScrollCamera(offset)
    Makie.cameracontrols!(moved, camera)
    scene = Scene(moved; camera = Makie.campixel!)
    area = ScrollArea(parent, moved, scene, camera, step, 0, 0, true, Resting(false), 0, 0, false, Sys.isapple())
    ## Outside the area, the contents see the pointer just beside them, unless the user drags it there.
    function follow()
        position, window = Vec2(from.mouseposition[]), parent.viewport[]
        inside = area.visible && (position in window || !isempty(from.mousebuttonstate))
        found = Tuple((inside ? position : minimum(window) .- 1.0) .- offset[])
        area.visible || found != mouse[] || return Consume(false)
        mouse.val = found
        return Consume(notify(mouse))
    end
    on(_ -> follow(), scene, from.mouseposition; priority = 100)
    on(_ -> (follow(); nothing), scene, offset)
    on(_ -> place!(area), scene, parent.viewport)
    on(scene, from.scroll) do (_, y)
        area.visible && Vec2(from.mouseposition[]) in parent.viewport[] || return Consume(false)
        scrolled!(area, FINGERS[], y, time())
        animate!(area)
        return Consume(true)
    end
    place!(area)
    return area
end

"""
    content_height!(area::ScrollArea, height)

Say how high the contents are, in points, which is how far the user can scroll.
"""
content_height!(area::ScrollArea, height) = (area.height = height; place!(area))

"Scroll so that `y` points of the contents are above the window, or as far as the contents go."
scroll!(area::ScrollArea, y) = (area.motion = Resting(false); move!(area, clamp(y, 0, scroll_length(area))))

"The part of the contents that the window shows, in the coordinates of `area.scene`."
visible_area(area::ScrollArea) = (window = area.parent.viewport[]; Rect2f(minimum(window) .- area.camera.offset[], widths(window)))

# How far the user can scroll down, in points.
scroll_length(area) = Float64(max(area.height - widths(area.parent.viewport[])[2], 0))

# The scene of the contents grows in steps of this many points in both directions. When it grows, Makie
# sends all the contents to the viewer again, so most changes of the window or of the contents must
# leave its size alone.
const SCROLL_ROOM = 2048
scroll_room(size) = SCROLL_ROOM * cld(max(ceil(Int, size), 1), SCROLL_ROOM)

# A hidden area lies this many points to the right of its place, outside every window.
const HIDDEN_OFFSET = 1 << 20

# Put the contents in their place, after the window or the contents changed their size.
function place!(area::ScrollArea)
    window = area.parent.viewport[]
    width, height = widths(window)
    area.moved.viewport[] = Rect2i(minimum(window), Vec2i(scroll_room(width), scroll_room(max(area.height, height))))
    return move!(area, within(area.motion, area))
end

# Where contents that rest or move are after a change of the size: only fingers and the spring keep them
# past their end.
within(::Motion, area) = clamp(area.scrolled, 0, scroll_length(area))
within(::Union{Following, Spring}, area) = area.scrolled

# Scroll down to `scrolled` points.
function move!(area::ScrollArea, scrolled)
    area.scrolled = scrolled
    above = widths(area.parent.viewport[])[2] - widths(area.moved.viewport[])[2]
    area.camera.offset[] = Vec2f(area.visible ? 0 : HIDDEN_OFFSET, above + scrolled)
    return
end

"""
    set_visible!(area::ScrollArea, visible::Bool)

Hide the contents of the area, or show them again. This takes no longer for many contents than for few,
because the viewer draws none of them again. The pointer finds none of the contents while they are hidden.
"""
function set_visible!(area::ScrollArea, visible::Bool)
    area.visible == visible && return
    area.visible = visible
    scroll!(area, area.scrolled)
    return
end

# ### Scrolls of the user

# A scroll with two fingers on a touchpad: how far down they moved the contents, in points, and whether
# they `:started`, `:moved` or `:ended`. In a browser, which doesn't tell, the phase is `:unknown`.
struct FingerScroll{phase}
    points::Float64
end
finger_scroll(::Nothing) = nothing
finger_scroll(fingers) = FingerScroll{Symbol(something(fingers["phase"], "unknown"))}(fingers["points"])

# Makie's `events(fig).scroll` gives only the steps of a scroll. While its listeners run, this holds what
# WgpuMakie's viewer tells about the fingers, or `nothing` for a mouse wheel and for other backends.
const FINGERS = Base.ScopedValues.ScopedValue{Union{Nothing, FingerScroll}}(nothing)

# A mouse wheel turned by `lines` steps, positive away from the user.
function scrolled!(area, ::Nothing, lines, now)
    target = clamp(glide_start(area.motion, area) - lines * area.step, 0, scroll_length(area))
    area.motion isa Gliding || (area.at = now)
    area.motion = Gliding(target)
    return
end
glide_start(motion::Gliding, area) = motion.target
glide_start(motion, area) = area.scrolled

# A browser smooths the scroll itself, and stops at the ends.
scrolled!(area, fingers::FingerScroll{:unknown}, lines, now) = scroll!(area, area.scrolled - fingers.points)

function scrolled!(area, fingers::FingerScroll{:started}, lines, now)
    start!(area, area.motion, fingers.points, now) && follow!(area, fingers.points, now)
    return
end
function scrolled!(area, fingers::FingerScroll{:moved}, lines, now)
    meet!(area, area.motion, now) && follow!(area, fingers.points, now)
    return
end
function scrolled!(area, fingers::FingerScroll{:ended}, lines, now)
    follow!(area, fingers.points, now)
    lift!(area, area.motion, now)
    return
end

# The fingers touch the touchpad, or macOS starts to send the movement after they left it. Returns
# whether the contents follow.
start!(area, motion, points, now) = grab!(area, now)
function start!(area, ::Resting, points, now)
    system = area.system_coasts && now - area.at < LIFT_TIME && abs(area.speed) > COAST_SPEED
    system || return grab!(area, now)
    area.motion = Coasting(true)
    return true
end
start!(area, ::Spring, points, now) = ignore!(area, points != 0, now) || grab!(area, now)

# The fingers move. Returns whether the contents follow.
meet!(area, motion, now) = grab!(area, now)
meet!(area, ::Following, now) = true
meet!(area, motion::Coasting, now) = motion.system || grab!(area, now)
meet!(area, ::Spring, now) = (ignore!(area, true, now); false)
meet!(area, motion::Resting, now) = !ignore!(area, motion.caught, now) && grab!(area, now)

# macOS goes on sending movement after the contents have reached their end. Returns whether this scroll is
# such a rest, which comes right after the one before.
function ignore!(area, possible, now)
    ignored = possible && area.system_coasts && now - area.at < LIFT_TIME
    ignored && (area.at = now)
    return ignored
end

# The contents follow the fingers from where they are.
function grab!(area, now)
    stop = clamp(area.scrolled, 0, scroll_length(area))
    area.motion = Following(stop + unstretch(area.scrolled - stop, window_height(area)))
    area.speed, area.at = 0, now
    return true
end

function follow!(area, points, now)
    area.speed = area.speed * exp(-max(now - area.at, 0) / SPEED_TIME) - points / SPEED_TIME
    area.at = now
    pull!(area, area.motion, points, now)
    return
end

pull!(area, motion, points, now) = nothing
function pull!(area, motion::Following, points, now)
    pulled = motion.pulled - points
    stop = clamp(pulled, 0, scroll_length(area))
    area.motion = Following(pulled)
    move!(area, stop + stretch(pulled - stop, window_height(area)))
    return
end
pull!(area, ::Coasting, points, now) = coast!(area, area.scrolled - points, now)

# The fingers leave the touchpad, or the movement that macOS sends ends.
lift!(area, motion, now) = nothing
lift!(area, ::Coasting, now) = (area.motion = Resting(false); area.speed = 0; nothing)
function lift!(area, ::Following, now)
    stop = clamp(area.scrolled, 0, scroll_length(area))
    coasts = !area.system_coasts && abs(area.speed) > COAST_SPEED
    area.motion = area.scrolled != stop ? Spring(stop, area.scrolled - stop, 0, now) :
        coasts ? Coasting(false) : Resting(false)
    return
end

# Move contents that coast to `next`. At their end, the spring catches them.
function coast!(area, next, now)
    stop = clamp(next, 0, scroll_length(area))
    next == stop || (area.motion = Spring(stop, 0, area.speed, now))
    move!(area, stop)
    return
end

window_height(area) = Float64(max(widths(area.parent.viewport[])[2], 1))

# How far the contents go past their end when the fingers pull them by `pull` points, in a window of
# the given height: about half as far at first, and never by more than the height.
stretch(pull, height) = sign(pull) * height * (1 - 1 / (abs(pull) * 0.55 / height + 1))
# The `pull` for which `stretch` gives `past`.
unstretch(past, height) = sign(past) * height / 0.55 * (1 / (1 - min(abs(past) / height, 0.99)) - 1)

# ### Motion without a scroll

# Whether the contents move on their own.
moves(motion) = false
moves(::Union{Gliding, Spring}) = true
moves(motion::Coasting) = !motion.system

# Move the contents to where they are at the time `now`.
advance!(area, now) = advance!(area, area.motion, now)
advance!(area, motion, now) = nothing
function advance!(area, motion::Gliding, now)
    target = clamp(motion.target, 0, scroll_length(area))
    next = target + (area.scrolled - target) * exp(-(now - area.at) / GLIDE_TIME)
    rests = abs(next - target) < 0.5
    rests && (area.motion = Resting(false))
    area.at = now
    move!(area, rests ? target : next)
    return
end
function advance!(area, motion::Coasting, now)
    slower = area.speed * exp(-(now - area.at) / COAST_TIME)
    next = area.scrolled + (area.speed - slower) * COAST_TIME
    area.speed, area.at = slower, now
    abs(slower) < 10 && (area.motion = Resting(false))
    coast!(area, next, now)
    return
end
function advance!(area, motion::Spring, now)
    ## The spring brings the contents back without swinging over the end. `area.at` stays the time of the
    ## last scroll, which `ignore!` needs.
    time = now - motion.since
    past = (motion.past + (motion.speed + SPRING_STIFFNESS * motion.past) * time) * exp(-SPRING_STIFFNESS * time)
    rests = time > 0.1 && abs(past) < 0.5
    rests && (area.motion = Resting(true); area.speed = 0)
    move!(area, rests ? min(motion.stop, scroll_length(area)) : motion.stop + past)
    return
end

# Move the contents step by step until they rest. The task runs on the main thread, as the commands of
# the user do, because Makie doesn't allow two threads to change a figure at the same time.
function animate!(area)
    (area.animated || !moves(area.motion)) && return
    area.animated = true
    task = @task while true
        goes_on = @lock FIGURE_LOCK begin
            try
                advance!(area, time())
                area.animated = moves(area.motion)
            catch
                area.animated = false
                rethrow()
            end
        end
        goes_on || break
        sleep(FRAME_TIME)
    end
    on_main_thread!(task)
    errormonitor(task)
    return
end

# # Moving an axis before Makie answers
#
# Makie calculates the limits of an axis, in Julia. In a webpage, its answer can take a tenth of a second, for example when the browser is on a phone. So
# the core moves the curves at once. Each *step* is a small movement or zoom of the fingers. The browser gives it to the core and to Julia, with a number:
#
#     fingers    step 1    step 2    step 3    step 4
#     Julia                          answer: limits after step 1      answer: limits after step 2
#     the core
#     shows      1         1, 2      1, 2, 3   limits + 2, 3, 4       limits + 3, 4
#
# When an answer comes, the core takes the camera of Makie from it, and repeats only the steps that Julia didn't know yet. So the curves
# never jump back while the fingers move, and once they rest, the figure is exactly that of Makie. The ticks, the grid and the labels always
# come from Makie.
#
# A step stretches and shifts what the scene shows, whatever its limits are. So it is the same for a scale such as `log10` and for a
# reversed axis.

"""
Show `x_step` times the width of the scene `number` and `y_step` times its height. The point at (`x`, `y`) stays where it is, in pixels from the upper left
corner of the frame. `step` is the number that the answer of Julia refers to.
"""
function zoom_scene!(core::At{Core}, step::Int, number::Int, x_step::Float64, y_step::Float64, x::Float64, y::Float64)
    left, top, width, height = exact_place(core, core.states[1].scenes[number].area)
    ## The camera of a scene has -1 at its left and lower edges, and 1 at its right and upper ones.
    still = (2 * (x - left) / width - 1, 1 - 2 * (y - top) / height)
    return take_step!(core, Movement(step, number, ZOOMS, 1 / x_step, still[1] * (1 - 1 / x_step), 1 / y_step, still[2] * (1 - 1 / y_step)))
end
"Move what the scene `number` shows by `x` pixels to the right and `y` pixels down. Contents that scroll move only up and down."
function shift_scene!(core::At{Core}, step::Int, number::Int, x::Float64, y::Float64)
    can_scroll(core.states[1].scenes[number]) && return take_step!(core, Movement(step, number, SCROLLS, 1, 0, 1, -y / Float64(core.px)))
    _, _, width, height = exact_place(core, core.states[1].scenes[number].area)
    return take_step!(core, Movement(step, number, SHIFTS, 1, 2x / width, 1, -2y / height))
end
const SHIFTS, ZOOMS, SCROLLS = 1, 2, 3

"The number of the scene at a place of the frame that a finger can move, or 0. The place is in pixels from the upper left corner."
movable_scene(core::At{Core}, x::Float64, y::Float64) = scene_at(scene -> (can_shift(scene) || can_scroll(scene)) && !takes_drags(core, scene, x, y), core, x, y)
can_shift(scene::At{Scene}) = scene.moves != (0, 0, 0, 0)
function scene_at(has::Has, core::At{Core}, x::Float64, y::Float64) where {Has}
    figure, found = core.states[core.user.state], 0
    for i in figure.order
        scene = figure.scenes[i]
        ## The last one lies above the others.
        scene.exists && scene.visible && is_at(core, scene.shown, x, y) && has(scene) && (found = i)
    end
    return found
end

is_at(core::At{Core}, area::NTuple{4, Float32}, x::Float64, y::Float64) =
    ((left, top, width, height) = exact_place(core, area); left <= x < left + width && top <= y < top + height)

# The left and upper edges of a part of the figure in the picture, its width and its height. `place` rounds them to whole pixels.
function exact_place(core::At{Core}, area::NTuple{4, Float32})
    x, y, width, height = map(Float64, area) .* Float64(core.px)
    return (core.corner[1] + x, core.size[2] - core.corner[2] - y - height, max(width, 1.0), max(height, 1.0))
end

function take_step!(core::At{Core}, step::Movement)
    push!(core.steps, step)
    figure = core.states[1]
    figure.version += 1
    for i in figure.order
        do_step!(figure, figure.scenes[i], step)
    end
    return nothing
end
# Linked axes move together: they have the same number in `moves`.
function do_step!(figure::At{Figure}, scene::At{Scene}, step::Movement)
    step.scene <= length(figure.scenes) || return nothing
    step.kind == SCROLLS && return scroll_scene!(figure, scene, figure.scenes[step.scene], step)
    (x, y), (x_lead, y_lead) = groups(scene, step.kind), groups(figure.scenes[step.scene], step.kind)
    moves_x, moves_y = x != 0 && x == x_lead, y != 0 && y == y_lead
    moves_x || moves_y || return nothing
    a, b = moves_x ? (step.x_scale, step.x_shift) : (1.0, 0.0)
    c, d = moves_y ? (step.y_scale, step.y_shift) : (1.0, 0.0)
    scene.projection = stretch(scene.projection, a, b, c, d)
    scene.projectionview = stretch(scene.projectionview, a, b, c, d)
    scene.changed = true
    return nothing
end
groups(scene::At{Scene}, kind::Int) = kind == SHIFTS ? (scene.moves[1], scene.moves[2]) : (scene.moves[3], scene.moves[4])
@noinline stretch(m::NTuple{16, Float32}, a::Float64, b::Float64, c::Float64, d::Float64) = ntuple(Val(16)) do i
    @inline
    row, last = (i - 1) & 3 + 1, m[(i - 1) | 3 + 1]
    row == 1 ? Float32(a * m[i] + b * last) : row == 2 ? Float32(c * m[i] + d * last) : m[i]
end

# Makie's figure has the steps up to `answered`. Forget those, and do the others again from the cameras that Makie gave.
function repeat_steps!(core::At{Core}, answered::Int)
    figure, steps = core.states[1], core.steps
    isempty(steps) && return nothing
    for i in figure.order
        scene = figure.scenes[i]
        scene.scrolled = 0
        (scene.moves == (0, 0, 0, 0) && scene.told_places == (scene.area, scene.shown)) && continue
        scene.projection, scene.projectionview = scene.told
        scene.area, scene.shown = scene.told_places
        scene.changed = true
    end
    kept = 0
    for step in steps
        step.number > answered || continue
        kept += 1
        steps[kept] = step
        for i in figure.order
            do_step!(figure, figure.scenes[i], step)
        end
    end
    steps.items.length = kept
    return nothing
end

# ## Scrolling
#
# A scene whose contents the user can scroll, such as the one that moves in a `ScrollArea` of Grafico, comes with these numbers:
#
#     up   down   coast time     left   bottom   width   height      left   bottom   width ...
#     └── how far the contents   └── a place where a control takes   └── the next place
#         can move, and how          the drag of a finger, such as
#         long they coast            a handle
#
# All are in units of the figure, but for the coast time: after a finger lifts, the contents move on, and lose 63 % of their speed in this many seconds.
can_scroll(scene::At{Scene}) = length(scene.scrolls) >= 3
"How long the contents of the scene `number` coast, in seconds, or 0 if the user can't scroll them."
coast_time(core::At{Core}, number::Int) = (scene = core.states[1].scenes[number]; can_scroll(scene) ? Float64(scene.scrolls[3]) : 0.0)

# Whether a control of the scene takes a drag that starts here. The controls have moved with the contents.
function takes_drags(core::At{Core}, scene::At{Scene}, x::Float64, y::Float64)
    for i in 4:4:(length(scene.scrolls) - 3)
        place = (scene.scrolls[i], scene.scrolls[i + 1] + Float32(scene.scrolled), scene.scrolls[i + 2], scene.scrolls[i + 3])
        is_at(core, place, x, y) && return true
    end
    return false
end

# Move `scene` if it is `moving` or lies in it. `figure.order` has each scene after its parent, so `moving` comes first and says how far.
function scroll_scene!(figure::At{Figure}, scene::At{Scene}, moving::At{Scene}, step::Movement)
    can_scroll(moving) || return nothing
    if scene == moving
        scene.scrolled = clamp(scene.scrolled + step.y_shift, -Float64(scene.scrolls[2]), Float64(scene.scrolls[1]))
    elseif !is_inside(figure, scene, step.scene)
        return nothing
    end
    (x, y, width, height), window = scene.told_places[1], moving.told_places[2]
    scene.area = (x, y + Float32(moving.scrolled), width, height)
    left, bottom = max(x, window[1]), max(scene.area[2], window[2])
    right, top = min(x + width, window[1] + window[3]), min(scene.area[2] + height, window[2] + window[4])
    scene.shown = (left, bottom, max(right - left, 0.0f0), max(top - bottom, 0.0f0))
    scene.changed = true
    return nothing
end
function is_inside(figure::At{Figure}, scene::At{Scene}, number::Int)
    parent = scene.parent
    while parent != 0
        parent == number && return true
        parent = figure.scenes[parent].parent
    end
    return false
end

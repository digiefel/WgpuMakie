# # What the user does with the mouse and with fingers
#
# A browser only says where the mouse and the fingers are. The core decides what that means, for a figure that Makie keeps up to date and for a saved one:
#
#     browser ── a finger went down, moved, … ──▶ `take_event!` ──▶ Makie's figure: events as from a mouse, and how far the fingers moved an axis
#             ── the mouse moved, scrolled, … ──▶                ──▶ saved figure: how far to turn, move or zoom a scene
#
# Fingers do the same in both:
#
#                    something that moves, such as the scene of an `Axis`     anything else, such as a 3D scene, a slider or a button
#     tap            click                                                    click
#     two taps       show everything, as a click with Ctrl does               the same
#     one finger     move                                                     drag, as the left button of a mouse does
#     hold, then
#     move           drag: this draws the rectangle to zoom                   drag
#     two fingers    move and zoom. Beside each other, they stretch           move and zoom, as the right button of a mouse and a pinch do
#                    only x of an axis, and above each other only y
#
# Contents that scroll move up and down, and coast after a flick. A saved figure has none. Over them, a finger that starts sideways drags, for example a slider. While a tool of
# the bar waits for a drag, for example to select points, an axis counts as anything else.
#
# In a saved figure, Makie isn't there to answer the mouse, so the core does that too:
#
#                      3D scene            flat scene with `cam2d!`
#     left button      turns               zooms to a rectangle, as in an `Axis`
#     right button     moves               moves
#     scroll, pinch    zooms               zooms
#     two clicks       show it as at the start
#
# These are the defaults of Makie's cameras. The settings of a camera in Julia choose other buttons, keys and speeds: see `is_on`. Fingers do what the table
# above says with any settings, unless these switch it off. A 3D scene also moves with keys, by default these, once the user has clicked on it:
#
#     W, A, S, D, R, F     move                    X, Y, Z            while one of them is down, movements go only along this axis, or turn around it
#     I, J, K, L, Q, E     turn                    Ctrl and a click   show all data
#     U, O, B, N           zoom                    Alt and a click    look at the point under the mouse

# These kinds are events and answers, with the numbers of `MEANINGS` in `window.jl`. `STEP` has the number of the last step in `move.jl`.
const MOVE, BUTTON, KEY, SCROLL, PINCH, SHIFT, ZOOM, STEP = 2, 3, 4, 9, 10, 11, 12, 13
# These are only events. The code of a finger is its number. `REST` says that time has passed, and `CANCEL` that the browser has taken the fingers for
# something else, such as to scroll the webpage.
const TOUCH, DRAG, LIFT, CANCEL, REST = 14, 15, 16, 17, 18
# These are only answers, for a scene of a saved figure: turn it by two angles, show the rectangle between the place of the last `MOVE` and this one, hide the
# rectangle, show the scene as at the start, and show another cursor; show all data, look at the point that shows at this pixel, and move for some seconds as the
# keys say, a bit for each of `MOVEMENTS`. The code of a `MOVE` says which axes are held: 1 for x, 2 for y and 4 for z, added up. `web/user.js` and
# `web/control.js` have a copy of these numbers.
const TURN, SELECT, HIDE, RESET, CURSOR, SHOW_ALL, LOOK_AT, FLY = 19, 20, 21, 22, 23, 24, 25, 26
const NO_CURSOR, CROSS, HAND, FIST = 0, 1, 2, 3

# The buttons and the keys have the numbers that GLFW gives them. The right Shift key has 4 more than the left one, and so have Ctrl and Alt.
const LEFT, RIGHT, SHIFT_KEY, CTRL, ALT = 0, 1, 340, 341, 342
# For a saved figure, the code of a `MOVE` says which of these keys are down: 1 for Ctrl, 2 for Shift and 4 for Alt, added up. The browser says so
# also while something else on the webpage has the keyboard. `FINGER` stands for a finger instead.
const FINGER = 8

# All times are in seconds, and all lengths in pixels of the webpage. A finger is never quite still, so it moves only once it has gone `SLACK`.
const HOLD, SECOND_CLICK, SLACK = 0.5, 0.35, 6.0

"""
Take an event at the time `now` in seconds, over a figure with `px` pixels for each pixel of the webpage. Returns the answers. After a finger went down, the
core needs an event `REST` when it has been there for `HOLD` seconds, and while contents coast, one for each frame.
"""
function take_event!(core::At{Core}, kind::Int, code::Int, x::Float64, y::Float64, px::Float64, now::Float64)
    user = core.user
    empty!(user.answers)
    user.px, user.now = px, now
    if kind == TOUCH
        touch!(core, code, (x, y))
    elseif kind == DRAG
        drag!(core, code, (x, y))
    elseif kind == LIFT
        lift!(core, code)
    elseif kind == CANCEL
        hold!(core, NO_BUTTON)
        user.fingers, user.coasts = 0, false
    elseif kind == REST
        rest!(core)
    else
        pass!(core, kind, code, x, y)
    end
    return user.answers
end
@noinline answer!(core::At{Core}, kind::Int, code::Int = 0, x::Float64 = 0.0, y::Float64 = 0.0) = push!(core.user.answers, Event(kind, code, x, y))
# Makie answers the events of a mouse, or in a saved figure the core.
pass!(core::At{Core}, kind::Int, code::Int = 0, x::Float64 = 0.0, y::Float64 = 0.0) = is_live() ? answer!(core, kind, code, x, y) : control!(core, kind, code, x, y)

# ## Fingers

function touch!(core::At{Core}, id::Int, at::Point)
    user = core.user
    user.fingers == 2 && return nothing
    user.fingers += 1
    set_finger!(user, user.fingers, id, at)
    user.is_new = user.fingers == 1
    if user.is_new
        user.start, user.began = at, user.now
        user.has_stopped, user.coasts, user.speed = user.coasts, false, 0
        user.scene = movable_scene(core, at...)
        user.coast_time = is_live() && user.scene != 0 ? coast_time(core, user.scene) : 0.0
        return nothing
    end
    ## The direction of the line between the fingers, within 30 degrees. In a saved figure, a flat scene keeps its shape.
    x, y = abs.(user.places[1] .- user.places[2])
    user.zooms = is_live() ? (x >= 0.58y, y >= 0.58x) : (true, true)
    return hold!(core, user.scene == 0 ? RIGHT : NO_BUTTON)
end

function drag!(core::At{Core}, id::Int, at::Point)
    user = core.user
    i = finger(user, id)
    ## The figure can start anew while a finger is down.
    i == 0 && return touch!(core, id, at)
    before = middle(user)
    if user.is_new
        right, down = at .- user.start
        ## A finger that moves up or down over a saved figure scrolls the webpage.
        (is_live() ? root(right^2 + down^2) : abs(right)) < SLACK * user.px && return nothing
        user.is_new = false
        is_live() && user.coast_time > 0 && abs(right) > abs(down) && (user.scene = 0)
        if user.scene == 0
            hold!(core, LEFT)
        else
            ## It starts to move from here, without a jump.
            return set_finger!(user, i, id, at)
        end
    end
    set_finger!(user, i, id, at)
    after = middle(user)
    user.scene != 0 && user.held == NO_BUTTON && return move_scene!(core, before, after)
    pass!(core, MOVE, FINGER, after.at...)
    user.fingers == 2 && pass!(core, PINCH, 0, after.far / before.far - 1)
    return nothing
end

function lift!(core::At{Core}, id::Int)
    user = core.user
    i = finger(user, id)
    i == 0 && return nothing
    if user.is_new && !user.has_stopped
        is_second = user.now - user.tapped < SECOND_CLICK
        is_live() && is_second && pass!(core, KEY, CTRL, 1.0)
        hold!(core, LEFT)
        hold!(core, NO_BUTTON)
        is_live() && is_second && pass!(core, KEY, CTRL, 0.0)
        user.tapped = is_second ? LONG_AGO : user.now
    elseif is_live() && !user.is_new && user.scene != 0 && user.coast_time > 0 && user.held == NO_BUTTON && user.fingers == 1
        slow_down!(user, 0.04)
        user.coasts = abs(user.speed) > 50 * user.px
    end
    user.is_new = false
    hold!(core, NO_BUTTON)
    i == 1 && (user.ids = reverse(user.ids); user.places = reverse(user.places))
    user.fingers -= 1
    return nothing
end

function rest!(core::At{Core})
    user = core.user
    if user.is_new && user.scene != 0 && user.now - user.began >= HOLD
        user.is_new = false
        hold!(core, LEFT)
        is_live() || announce_rectangle!(core)
    end
    is_live() || fly!(core)
    if is_live() && user.coasts
        speed = user.speed
        slow_down!(user, user.coast_time)
        shift!(core, user.scene, (0.0, (speed - user.speed) * user.coast_time))
        user.coasts = abs(user.speed) > 10 * user.px
    end
    return nothing
end

# A speed loses 63 % in `time` seconds.
function slow_down!(user::At{User}, time::Float64)
    user.speed *= exp((user.moved - user.now) / time)
    user.moved = user.now
    return nothing
end

# Hold a button down where the fingers are, or let go of it.
function hold!(core::At{Core}, button::Int)
    user = core.user
    user.held == button && return nothing
    user.held == NO_BUTTON || pass!(core, BUTTON, user.held, 0.0)
    if button != NO_BUTTON
        pass!(core, MOVE, FINGER, middle(user).at...)
        pass!(core, BUTTON, button, 1.0)
    end
    user.held = button
    return nothing
end

function move_scene!(core::At{Core}, before, after)
    user = core.user
    pass!(core, MOVE, FINGER, after.at...)
    by = after.at .- before.at
    shift!(core, user.scene, by)
    if is_live()
        slow_down!(user, 0.04)
        user.speed += by[2] / 0.04
    end
    if user.fingers == 2
        both = before.far / after.far
        steps = user.zooms == (true, true) ? (both, both) : ifelse.(user.zooms, before.apart ./ after.apart, 1.0)
        zoom!(core, user.scene, steps, after.at)
    end
    return nothing
end

function finger(user::At{User}, id::Int)
    for i in 1:user.fingers
        (i == 1 ? user.ids[1] : user.ids[2]) == id && return i
    end
    return 0
end
function set_finger!(user::At{User}, i::Int, id::Int, at::Point)
    user.ids = i == 1 ? (id, user.ids[2]) : (user.ids[1], id)
    user.places = i == 1 ? (at, user.places[2]) : (user.places[1], at)
    return nothing
end
# The middle of the fingers, how far they are apart, and that in x and in y. Fingers that are close together in one direction would zoom without limit there.
function middle(user::At{User})
    a, b = user.places
    user.fingers == 1 && (b = a)
    x, y = abs.(a .- b)
    return (at = (a .+ b) ./ 2, far = max(root(x^2 + y^2), 1.0), apart = max.((x, y), 20 * user.px))
end

# ## Move and zoom a scene
#
# The core shows the step at once, and Makie takes the same one later. In a saved figure, JavaScript moves the camera with the functions of Makie. Lengths and
# places are then in units of the figure, which count from its lower left corner.

function shift!(core::At{Core}, scene::Int, (right, down)::Point)
    if !is_live()
        can_be_on(core, scene, SHIFTS_IT) || return nothing
        speed = camera(core, scene).speeds.shifts / core.px
        say_place!(core, scene)
        return answer!(core, SHIFT, scene, speed * right, -speed * down)
    end
    user = core.user
    user.step += 1
    shift_scene!(core, user.step, scene, right, down)
    answer!(core, SHIFT, scene, right, down)
    return answer!(core, STEP, user.step)
end
"Show `steps` times the width and the height of what the scene shows. The place `at` stays where it is."
function zoom!(core::At{Core}, scene::Int, steps::Point, at::Point)
    if !is_live()
        can_be_on(core, scene, ZOOMS_IT) || return nothing
        left, low, width, height = map(Float64, camera(core, scene).area)
        return zoom_camera!(core, scene, steps, camera(core, scene).speeds.zooms_at_mouse ? in_figure(core, at) : (left + width / 2, low + height / 2))
    end
    user = core.user
    user.step += 1
    zoom_scene!(core, user.step, scene, steps..., at...)
    answer!(core, ZOOM, scene, steps...)
    return answer!(core, STEP, user.step)
end
function zoom_camera!(core::At{Core}, scene::Int, steps::Point, at::Point)
    answer!(core, MOVE, 0, at...)
    return answer!(core, ZOOM, scene, steps...)
end
in_figure(core::At{Core}, (x, y)::Point) = ((x - core.corner[1]) / core.px, (core.size[2] - core.corner[2] - y) / core.px)

# ## The mouse in a saved figure

function control!(core::At{Core}, kind::Int, code::Int, x::Float64, y::Float64)
    user = core.user
    if kind == MOVE
        by = (x, y) .- user.mouse
        user.mouse, user.is_finger = (x, y), code == FINGER
        user.is_finger || foreach(((bit, key),) -> agree!(user, key, code & bit != 0), ((1, CTRL), (2, SHIFT_KEY), (4, ALT)))
        user.is_click &= by == (0.0, 0.0)
        show_cursor!(core)
        if user.action == SELECT
            show_rectangle!(core, user.corner, user.mouse)
        elseif user.action == TURN
            ## Makie turns a scene by this angle for each unit of the figure.
            angle = 0.008 * camera(core, user.grabbed).speeds.turns / core.px
            say_place!(core, user.grabbed)
            answer!(core, TURN, user.grabbed, -angle * by[2], -angle * by[1])
        elseif user.action == SHIFT
            shift!(core, user.grabbed, by)
        end
    elseif kind == KEY
        user.is_finger = false
        flies = movements(core) != 0
        set_down!(user, code, x != 0)
        flies || (user.moved = user.now)
        x == 1 && user.grabbed != 0 && is_on(core, user.grabbed, SHOWS_ALL) && answer!(core, SHOW_ALL, user.grabbed)
    elseif kind == BUTTON && x == 1
        user.button == NO_BUTTON || return nothing
        user.grabbed = camera_at(core, user.mouse)
        user.grabbed == 0 && return nothing
        user.is_finger || set_down!(user, code, true)
        user.button, user.corner, user.is_click, user.moved = code, user.mouse, true, user.now
        user.action = action(core, user.grabbed, code)
        user.action == SHOW_ALL && answer!(core, SHOW_ALL, user.grabbed)
    elseif kind == BUTTON
        user.button == code || return nothing
        looks = !user.is_finger && is_on(core, user.grabbed, LOOKS_AT)
        set_down!(user, code, false)
        user.button = NO_BUTTON
        user.action == SELECT && choose_rectangle!(core)
        user.is_click &= user.action != SHOW_ALL && !looks
        user.action = STAY
        if looks
            say_place!(core, user.grabbed)
            answer!(core, LOOK_AT, user.grabbed, map(floor, user.mouse)...)
        end
        user.is_click || return nothing
        is_second = user.now - user.clicked < SECOND_CLICK
        is_second && answer!(core, RESET, user.grabbed)
        user.clicked = is_second ? LONG_AGO : user.now
    elseif kind == SCROLL || kind == PINCH
        scene = user.button == NO_BUTTON ? camera_at(core, user.mouse) : user.grabbed
        (scene == 0 || !(user.is_finger ? can_be_on(core, scene, ZOOMS_IT) : is_on(core, scene, ZOOMS_IT))) && return nothing
        ## Browsers turn a scroll with Shift to the side.
        up = y == 0 && (is_down(user, SHIFT_KEY) || is_down(user, SHIFT_KEY + 4)) ? x : y
        step = kind == SCROLL ? exp(-camera(core, scene).speeds.zooms * up) : 1 / (1 + x)
        zoom!(core, scene, (step, step), user.mouse)
    end
    return nothing
end

camera(core::At{Core}, scene::Int) = core.states[core.user.state].scenes[scene]
# The scene at a place whose camera JavaScript can move, or 0.
camera_at(core::At{Core}, at::Point) = scene_at(scene -> length(scene.presses) > 0, core, at...)

# What a button does to a scene: `SHOW_ALL`, `SHIFT`, `TURN`, `SELECT` or nothing. A finger holds the left button down, and two fingers the right one.
const STAY = 0
function action(core::At{Core}, scene::Int, button::Int)
    if core.user.is_finger
        button == RIGHT && return can_be_on(core, scene, SHIFTS_IT) ? SHIFT : STAY
        can_be_on(core, scene, TURNS_IT) && return TURN
    else
        is_on(core, scene, SHOWS_ALL) && return SHOW_ALL
        is_on(core, scene, SHIFTS_IT) && return SHIFT
        is_on(core, scene, TURNS_IT) && return TURN
    end
    return button == LEFT && can_shift(camera(core, scene)) ? SELECT : STAY
end

# ### Keys and buttons that are down

is_down(user::At{User}, key::Int) = any(==(key + 1), user.down)
function set_down!(user::At{User}, key::Int, is_now::Bool)
    is_down(user, key) == is_now && return nothing
    (from, to) = is_now ? (0, key + 1) : (key + 1, 0)
    ## Of more than eight keys, the last ones don't count.
    place = something(findfirst(==(from), user.down), 0)
    user.down = ntuple(i -> i == place ? to : user.down[i], Val(8))
    return nothing
end
# The browser says whether one of the two Ctrl keys is down, and so for Shift and Alt. The left one counts if it hasn't said which.
function agree!(user::At{User}, key::Int, is_now::Bool)
    (is_down(user, key) || is_down(user, key + 4)) == is_now && return nothing
    set_down!(user, key, is_now)
    is_now || set_down!(user, key + 4, false)
    return nothing
end

# The settings of a camera that say what has to be down, in the order in which `save` writes them. After these come `MOVEMENTS` more for keys that move
# the camera as long as they are down, in the order of `fly` in `gen/core/makie.jl`.
const TURNS_IT, SHIFTS_IT, ZOOMS_IT, SHOWS_ALL, LOOKS_AT, HOLDS_X, HOLDS_Y, HOLDS_Z, MOVEMENTS = 1, 2, 3, 4, 5, 6, 7, 8, 16

# A setting such as `Keyboard.left_shift & (Mouse.left | Mouse.right)` is a list of steps, and they work on a pile of answers. Each key or button puts on whether it is
# down, and `AND` and `OR` put one answer in place of two:
#
#     5   340   0   1   OR   AND                 340 is Shift, 0 the left button and 1 the right one
#     │    └──────── steps ────┘
#     how many steps
#
# `EXACTLY + n` puts on whether n keys and buttons are down, for `Exclusively`. The pile is a number, whose lowest bit is the answer on top.
const OFF, ON, AND, OR, NOT, EXACTLY = 1000, 1001, 1002, 1003, 1004, 1005
function is_on(core::At{Core}, scene::Int, setting::Int)
    user, steps = core.user, camera(core, scene).presses
    first, count = steps_of(steps, setting)
    pile = 0
    for i in first:(first + count - 1)
        step, top = steps[i], pile & 1
        if step == AND
            pile = (pile >> 1) & (top | ~1)
        elseif step == OR
            pile = (pile >> 1) | top
        elseif step == NOT
            pile ⊻= 1
        else
            answer = step >= EXACTLY ? sum(map(key -> Int(key != 0), user.down)) == step - EXACTLY : step == ON || is_down(user, step)
            pile = pile << 1 | answer
        end
    end
    return pile & 1 == 1
end
# Fingers don't ask for keys, only whether a setting is `false`.
function can_be_on(core::At{Core}, scene::Int, setting::Int)
    steps = camera(core, scene).presses
    first, count = steps_of(steps, setting)
    return count > 1 || steps[first] != OFF
end
function steps_of(steps, setting::Int)
    at = 1
    for _ in 2:setting
        at += steps[at] + 1
    end
    return at + 1, steps[at]
end

# Say where the mouse is, and which axes are held.
function say_place!(core::At{Core}, scene::Int)
    held = 0
    for (bit, setting) in ((1, HOLDS_X), (2, HOLDS_Y), (4, HOLDS_Z))
        is_on(core, scene, setting) && (held |= bit)
    end
    return answer!(core, MOVE, held, in_figure(core, core.user.mouse)...)
end

# The keys that move the camera of the scene that the user clicked last, a bit for each.
function movements(core::At{Core})
    scene, bits = core.user.grabbed, 0
    scene == 0 && return 0
    for i in 1:MOVEMENTS
        is_on(core, scene, HOLDS_Z + i) && (bits |= 1 << (i - 1))
    end
    return bits
end
function fly!(core::At{Core})
    user, bits = core.user, movements(core)
    bits == 0 && return nothing
    say_place!(core, user.grabbed)
    answer!(core, FLY, user.grabbed, user.now - user.moved, Float64(bits))
    user.moved = user.now
    return nothing
end

function show_cursor!(core::At{Core})
    user = core.user
    scene = user.button == NO_BUTTON ? camera_at(core, user.mouse) : user.grabbed
    does = scene == 0 || user.button != NO_BUTTON ? user.action : action(core, scene, LEFT)
    cursor = scene == 0 ? NO_CURSOR : does == SELECT ? CROSS : does == STAY ? NO_CURSOR : user.button == NO_BUTTON ? HAND : FIST
    return answer!(core, CURSOR, cursor)
end

# A square around the finger says that a rectangle begins.
function announce_rectangle!(core::At{Core})
    user = core.user
    user.is_click = false
    return show_rectangle!(core, user.mouse .- 30 * user.px, user.mouse .+ 30 * user.px)
end
function show_rectangle!(core::At{Core}, corner::Point, other::Point)
    (left, right), (low, high) = sides(core, corner, other)
    answer!(core, MOVE, 0, left, low)
    return answer!(core, SELECT, core.user.grabbed, right, high)
end
# The user has let go: show what is in the rectangle, and hide it. A click leaves the scene as it is.
function choose_rectangle!(core::At{Core})
    user = core.user
    answer!(core, HIDE, user.grabbed)
    (left, right), (low, high) = sides(core, user.corner, user.mouse)
    min(right - left, high - low) > 4 || return nothing
    x, y, width, height = map(Float64, core.states[user.state].scenes[user.grabbed].area)
    steps = ((right - left) / width, (high - low) / height)
    ## The place that a zoom to the rectangle leaves where it is. If the rectangle is as wide as the scene, all places are.
    still(low, step) = step == 1 ? 0.0 : low / (1 - step)
    return zoom_camera!(core, user.grabbed, steps, (x + still(left, steps[1]), y + still(low, steps[2])))
end
# The left and right side of the rectangle, and its lower and upper side, in units of the figure from the corner of the scene. It ends at the edges of the scene.
function sides(core::At{Core}, corner::Point, other::Point)
    x, y, width, height = map(Float64, core.states[core.user.state].scenes[core.user.grabbed].area)
    a, b = in_figure(core, corner), in_figure(core, other)
    return minmax(clamp(a[1] - x, 0.0, width), clamp(b[1] - x, 0.0, width)), minmax(clamp(a[2] - y, 0.0, height), clamp(b[2] - y, 0.0, height))
end

# # The thread of the windows
#
# A window has to answer the system all the time, also while Julia's main thread computes what the user typed in the REPL, and while
# Julia collects garbage. A system lets only the thread that opened a window use it, so on Linux and Windows the viewer has a thread
# for all its windows:
#
#     Julia's main thread:   figure ──▶ describe! ──▶ message ──▶ tell!
#                              ▲                                    │ last figure that the core knows
#            what the user did │                                    ▼
#     viewer's thread:       window ◀──────────────── draw ◀────── core
#
# The library starts the thread, and Julia doesn't know it. So Julia's garbage collector, which stops every thread of Julia, never stops
# this one. In return, the thread can use nothing of Julia. It writes down what the user did, and Julia reads it later.
#
# macOS allows windows only on the main thread. There the program calls `poll!` to give the windows their events, and a window doesn't
# answer while the program computes. The thread of the library then only draws:
#
#     main thread:       figure ──▶ tell! ──▶ core          `poll!` ──▶ window: input, size
#                                              │ signal `work`
#                                              ▼
#     viewer's thread:                       draw ──▶ the layer of the window
"Whether the windows belong to the thread of the library. On macOS they belong to the main thread, and the thread only draws."
const WINDOWS_HAVE_THREAD = !Sys.isapple()

# ## Tasks for the thread

@enum TaskKind::Int OPEN = 1 HIDE CLOSE SHOW SIZE PLACE TITLE SCALE RATE
struct Task <: Record
    kind::TaskKind
    window::Address
    figure::Address
    a::Int
    b::Int
    text::Address
    is_visible::Bool
    result::UInt64
    is_done::Bool
end
Task(kind; window = Address(0), figure = Address(0), a = 0, b = 0, text = Address(0), is_visible = true) =
    Task(kind, window, figure, a, b, text, is_visible, UInt64(0), false)

"""
Let the thread of the windows do a task, wait until it has, and return the result. Returns 0 without doing the task if the thread has
ended: a program can still close its windows while it ends.
"""
function ask!(app::At{App}, task::Task)
    lock!(app.lock)
    if WINDOWS_HAVE_THREAD && app.stops
        unlock!(app.lock)
        return UInt64(0)
    end
    at = new!(app.region, task)
    if WINDOWS_HAVE_THREAD
        push!(app.tasks, address(at))
        unlock!(app.lock)
        wake(app)
        lock!(app.lock)
        while !at.is_done
            wait!(app.done, app.lock)
        end
    else
        unlock!(app.lock)
        do_task!(app, at)
        lock!(app.lock)
    end
    result = at.result
    give_back!(app.region, at)
    unlock!(app.lock)
    return result
end
"Let the thread of the library look for something to do."
function wake(app::At{App})
    WINDOWS_HAVE_THREAD && return @glfw app.glfw.glfwPostEmptyEvent()::Cvoid
    lock!(app.lock)
    app.has_work = true
    signal!(app.work)
    unlock!(app.lock)
    return nothing
end

function do_task!(app::At{App}, task::At{Task})
    window, kind = At{Window}(task.window), task.kind
    if kind == OPEN
        task.result = address(open_window!(app, task.a, task.b, task.text, task.is_visible))
    elseif kind == HIDE
        viewer_on_close(window.handle)
    elseif kind == CLOSE
        close_window!(window)
    elseif kind == SHOW
        lock!(app.frames)
        window.figure = At{Figure}(task.figure)
        unlock!(app.frames)
        ## On other systems this is the thread that draws, and it does so after its tasks.
        WINDOWS_HAVE_THREAD || wake(app)
    elseif kind == SIZE
        resize_window!(window, task.a, task.b)
    elseif kind == PLACE
        @glfw app.glfw.glfwSetWindowPos(window.handle::Handle, (task.a % Cint)::Cint, (task.b % Cint)::Cint)::Cvoid
    elseif kind == TITLE
        @glfw app.glfw.glfwSetWindowTitle(window.handle::Handle, task.text::Address)::Cvoid
    elseif kind == SCALE
        task.result = reinterpret(UInt64, main_scale(app))
    elseif kind == RATE
        task.result = main_rate(app) % UInt64
    end
    return nothing
end
function do_tasks!(app::At{App})
    lock!(app.lock)
    ## If the core found a fault during a task, `escape_fault` leads here again. The task has failed, and who asked for it still waits.
    finish_task!(app)
    ## Another task can come while this thread does one.
    while !isempty(app.tasks)
        app.task = take_first!(app.tasks)
        unlock!(app.lock)
        do_task!(app, At{Task}(app.task))
        lock!(app.lock)
        finish_task!(app)
    end
    unlock!(app.lock)
    return nothing
end
# Let the thread that asked for the current task go on. It gives back the memory of the task. The caller holds the lock.
function finish_task!(app::At{App})
    app.task == 0 && return nothing
    At{Task}(app.task).is_done = true
    app.task = Address(0)
    signal!(app.done)
    return nothing
end
function take_first!(items)
    first = items[1]
    for i in 2:length(items)
        items[i - 1] = items[i]
    end
    set_length!(items, length(items) - 1)
    return first
end

# ## The life of the thread

function start_glfw!(app::At{App})
    works = (@glfw app.glfw.glfwInit()::Cint) == Cint(1)
    works || glfw_fault!(app, t"The viewer finds no screen for a window: ")
    works && (app.on_wayland = Sys.islinux() && (@glfw app.glfw.glfwGetPlatform()::Cint) == PLATFORM_WAYLAND)
    return works
end

# What the thread does as long as the program runs.
function viewer_live(place::Address)
    app = At{App}(place)
    if WINDOWS_HAVE_THREAD
        works = start_glfw!(app)
        lock!(app.lock)
        app.runs, app.failed = works, !works
        signal!(app.done)
        unlock!(app.lock)
        works || return C_NULL
    end
    live!(app)
    return C_NULL
end
viewer_go_on(place::Address) = live!(At{App}(place))
function live!(app::At{App})
    while true
        WINDOWS_HAVE_THREAD && do_tasks!(app)
        app.stops && return nothing
        ## Before the wait, because a task can change a window without an event: Wayland tells a new size within the call that asks for it.
        pause = draw_windows!(app)
        if !WINDOWS_HAVE_THREAD
            pause == PLAY ? wait_for_turn!(app) : wait_for_work!(app)
        elseif pause == 0
            @glfw app.glfw.glfwWaitEvents()::Cvoid
        else
            @glfw app.glfw.glfwWaitEventsTimeout(pause::Cdouble)::Cvoid
        end
    end
end
# Trial: an animation with 60 steps per second gets one frame for each step, on every second refresh of a screen with 120. Drawing at each refresh shows every
# step twice, and if that takes longer than a refresh, steps stay on the screen for one, two or three refreshes in turn, which looks like flashes.
const EVERY = UInt64(2)
function wait_for_turn!(app::At{App})
    lock!(app.lock)
    while app.refreshes < app.frame_at + EVERY && !app.stops
        wait!(app.work, app.lock)
    end
    ## After a late frame, count from now on.
    app.frame_at = app.refreshes < app.frame_at + 2 * EVERY ? app.frame_at + EVERY : app.refreshes
    app.has_work = false
    unlock!(app.lock)
    return nothing
end
# A window that could not draw needs no pause here: `poll!` asks for its frame again.
function wait_for_work!(app::At{App})
    lock!(app.lock)
    while !app.has_work
        wait!(app.work, app.lock)
    end
    app.has_work = false
    unlock!(app.lock)
    return nothing
end

"""
Leave the work on a figure in which the core found a fault. The library has no errors as Julia does, and a fault must not end the program,
so it goes on elsewhere, and the figure counts as failed:

    thread                 goes on
    ─────────────────────  ─────────────────────────────────────────────────────────────────────────────────────
    of the library         with the next event, further down on its stack, which only faults make longer
    of the program         in the C function that it gave to `viewer_card`. In Julia, that throws an error

If this returns, neither is possible, and the program ends. Nothing here may use a function that can fail, such as making a list longer,
because StaticCompiler compiles each exported function on its own, and the copies of functions that call each other in a circle stay in the
file.
"""
function escape_fault()
    figure = At{Figure}(load(Address, Address(@exported(viewer_drawing_address))))
    address(figure) == 0 && return nothing
    figure.failed = true
    on_fault, app = figure.card.on_fault, the_app()
    draws_windows = address(app) != 0 && app.thread != 0 && is_this_thread(app.thread)
    unlock_for!(figure)
    if draws_windows
        ## See `draw_windows!`.
        unlock!(app.frames)
        tell_program(app)
        ## Called by its address in the app, because this function is a part of `viewer_go_on`: StaticCompiler can neither find the types of
        ## a function that leads back to itself, nor look up the name of a function within that function.
        app.go_on == C_NULL || ccall(app.go_on, Cvoid, (Address,), address(app))
        end_this_thread()
    end
    on_fault == C_NULL || ccall(on_fault, Cvoid, ())
    return nothing
end
# When a window tries again to draw, in seconds. X11 gives no texture if the size changes at the same moment.
const RETRY = 0.01
# The wait for input between two frames of a transition, in seconds. The screen sets their rate: wgpu gives a texture to draw on only when the screen
# has shown an earlier one.
const PLAY = 0.001
# Returns for how many seconds to wait for input before the next try, or 0 if every window shows its figure.
function draw_windows!(app::At{App})
    pause = 0.0
    lock!(app.frames)
    for address in app.windows
        window = At{Window}(address)
        window.resizes && continue
        draw_window!(window) || (pause = RETRY)
        ## On Wayland, an event comes when the next frame is due.
        pause == 0 && window.next_frame == C_NULL && min(window.screen.width, window.screen.height) > 0 && plays(window) && (pause = PLAY)
    end
    unlock!(app.frames)
    return pause
end

"""
Make the app, and start GLFW, which the program has loaded as `library`. Returns 0 if there is no screen for a window, and `faults` of
the card says why. The other arguments are fields of the `App`.
"""
function open_app(card::At{Card}, library::Ptr{Cvoid}, tell::Ptr{Cvoid}, listener::Ptr{Cvoid}, resized::Ptr{Cvoid}, layer::Ptr{Cvoid})
    app = At{App}(take(sizeof(App)))
    address(app) == 0 && fault()
    store!(address(app), App(card, Glfw(), Items{Address}(app.own), Region(), Lock(), Region(), Items{Address}(app.region), 0, Signal(), 0, @exported(viewer_go_on),
        Lock(), Signal(), false, false, false, false, false, false, C_NULL, 0, tell, listener, resized, layer, UInt64(0), UInt64(0)))
    set_up!(app.lock)
    set_up!(app.done)
    set_up!(app.frames)
    set_up!(app.work)
    load_functions!(app.glfw, library)
    store!(Address(@exported(viewer_app_address)), address(app))
    WINDOWS_HAVE_THREAD || start_glfw!(app) || return At{App}(0)
    app.thread = start_thread(app.region, @exported(viewer_live), Ptr{Cvoid}(address(app)))
    lock!(app.lock)
    app.failed = app.thread == 0
    WINDOWS_HAVE_THREAD || (app.runs = !app.failed)
    while !(app.runs || app.failed)
        wait!(app.done, app.lock)
    end
    unlock!(app.lock)
    return app.runs ? app : At{App}(0)
end
"End the thread. The windows vanish when the process ends."
function stop!(app::At{App})
    app.thread == 0 && return nothing
    ## Under the lock, so that `ask!` adds no task from now on.
    lock!(app.lock)
    app.stops = true
    unlock!(app.lock)
    wake(app)
    join_thread(app.thread)
    app.thread = Address(0)
    ## Nobody does the tasks that still wait.
    lock!(app.lock)
    finish_task!(app)
    while !isempty(app.tasks)
        app.task = take_first!(app.tasks)
        finish_task!(app)
    end
    unlock!(app.lock)
    return nothing
end

"Give the windows the events that wait, and let the thread draw those that changed. Only for macOS, on the main thread."
function poll!(app::At{App})
    @glfw app.glfw.glfwPollEvents()::Cvoid
    for window in app.windows
        needs_frame(At{Window}(window)) && return wake(app)
    end
    return nothing
end

# # Windows
#
# The windows belong to the viewer's thread in the library: see `src/host/thread.jl`. Julia asks it to open, change and close them, and reads
# what the user did. So while Julia computes or collects garbage, a window follows its size, shows its figure and closes. On
# macOS, which allows windows only on the main thread, all of that waits for `take_input!`, and the library's thread only draws.

abstract type Event end
# The window has a new size, in pixels.
struct Resized <: Event
    width::Int
    height::Int
end
# The pointer moved to `x`, `y`, in pixels from the upper left corner of the part to draw on.
struct Moved <: Event
    x::Float64
    y::Float64
end
# A button of the mouse, or a key, by its number in GLFW.
struct ButtonPressed <: Event
    button::Int
    pressed::Bool
end
struct KeyPressed <: Event
    key::Int
    # 1 if the key is down now, 0 if it is up, and 2 while the user holds it.
    action::Int
end
struct Typed <: Event
    character::Char
end
# A character of the text that the user composes, or 0 before its first one: see `typing.jl`.
struct Composed <: Event
    character::Char
end
# The pointer came into the window or left it, and the window got the keyboard or lost it.
struct Entered <: Event
    inside::Bool
end
struct Focused <: Event
    focused::Bool
end
struct Dropped <: Event
    files::Vector{String}
end
# The user scrolled by `x` to the left and `y` up: by points with a touchpad, and by steps with a wheel. `phase` is
# `:started`, `:moved` or `:ended` for a touchpad, and `:wheel` for a wheel. macOS goes on sending the movement after
# a flick, from another `:started` to another `:ended`.
struct Scrolled <: Event
    x::Float64
    y::Float64
    phase::Symbol
end
# Two fingers moved apart: the picture should grow by the factor `1 + growth`.
struct Pinched <: Event
    growth::Float64
end
# Fingers on a touchscreen moved the contents of the scene with this number by so many pixels to the right and down.
struct Shifted <: Event
    scene::Int
    x::Float64
    y::Float64
end
# Two of them changed how much the scene shows: so many times its width and its height. The place of the last `Moved` stays where it is.
struct Zoomed <: Event
    scene::Int
    x::Float64
    y::Float64
end

# ## The app

"Whether the windows belong to the thread of the library. On macOS they belong to Julia's main thread, and the thread only draws."
const WINDOWS_HAVE_THREAD = !Sys.isapple()

# Tells Julia's main thread that a window has something to look at.
const LOOK = Base.Event(true)

struct App
    app::Address
    # The library wakes Julia with this.
    signal::Base.AsyncCondition
end
"What all windows of this Julia process share. A computer without a screen gives an error."
const app = Base.OncePerProcess{App}() do
    signal = Base.AsyncCondition(_ -> notify(LOOK))
    resized, layer = functions_for_library()
    card, glfw = device().card, GLFW()
    app = @viewer viewer_app(card::Address, glfw::Ptr{Cvoid}, cglobal(:uv_async_send)::Ptr{Cvoid}, signal.handle::Ptr{Cvoid}, resized::Ptr{Cvoid}, layer::Ptr{Cvoid})::Address
    app == C_NULL && check(device(), false)
    ## Other threads call Julia until they are stopped, also when Julia has ended and the program closes the rest of its libraries.
    atexit() do
        foreach(window -> release_link!(window.clock), values(WINDOWS))
        @viewer viewer_stop(app::Address)::Cvoid
    end
    return App(app, signal)
end

"The pixels of a point on the main screen, or 1 on a computer without one."
function main_scale()
    app = try
        Desktop.app().app
    catch
        return 1.0
    end
    return @viewer viewer_main_scale(app::Address)::Float64
end
"Let the viewer's thread look whether a figure changed."
wake() = (app = Desktop.app().app; @viewer viewer_wake(app::Address)::Cvoid)

# ## Windows

# What the library tells about a window: see `WindowState` in `src/host/library.jl`.
struct WindowState
    native::Ptr{Cvoid}
    screen::Address
    width::Int
    height::Int
    scale::Float64
    is_open::UInt32
    is_minimized::UInt32
    is_hovered::UInt32
    is_drawn::UInt32
    has_failed::UInt32
    has_new_size::UInt32
    has_events::UInt32
    waits::UInt32
    is_bgra::UInt32
    frames::Int
end

"Where the user types in the window, in points from its upper left corner, and the height of the cursor there."
struct WindowCursor
    x::Float64
    y::Float64
    height::Float64
end

"""
    Window(title, width, height; visible = true)

A window with a part to draw on of `width` × `height` points. `events!(window)` takes what the user did since the last call,
`show!(window, figure)` shows a [`Figure`](@ref) in it, and `close(window)` closes it.

`window.width` and `window.height` are its size in pixels, and `window.scale` says how many pixels a point has: 2 on most screens of a Mac,
and what the user chose in the settings elsewhere.
"""
mutable struct Window
    window::Address
    const state::Base.RefValue{WindowState}
    # Events that come around the library, from Julia's main thread: see `scrolling.jl`.
    const added::Vector{Event}
    # The figure that the window shows, so that Julia keeps it.
    figure::Union{Nothing, Figure}
    # Whether the user can see some of the window: see `refresh.jl`.
    seen::Bool
    # Whether the figure should be looked at: the screen has refreshed since the last time, or the window has a new size.
    refreshed::Bool
    # Whether the window waits until something happens, and what ends this wait.
    @atomic rests::Bool
    # Whether the window has rested since the last tick of its figure.
    rested::Bool
    const woken::Base.Event
    const clock::ScreenClock
    # On macOS, what draws the window at a new size.
    resized::Any
    # Where the user types, and on macOS the text that the user composes there: see `composing.jl`.
    cursor::Union{Nothing, WindowCursor}
    composed::String
end

const WINDOWS = Dict{Address, Window}()

function Window(title, width, height; visible = true)
    app = Desktop.app().app
    window = @viewer viewer_open_window(app::Address, width::UInt32, height::UInt32, title::Cstring, visible::UInt32)::Address
    window == C_NULL && check(device(), false)
    state = Ref(look(window))
    rate = @viewer viewer_main_rate(app::Address)::UInt32
    opened = WINDOWS[window] = Window(window, state, Event[], nothing, true, true, false, false, Base.Event(true), ScreenClock(state[].native, rate), Returns(nothing), nothing, "")
    listen_to_scrolls!()
    start_on_main_thread(() -> follow_screen(opened))
    return opened
end
function look(window::Address)
    state = Ref{WindowState}()
    @viewer viewer_look(window::Address, state::Ref{WindowState})::Cvoid
    return state[]
end
# Look at the window anew. A closed one keeps its last state.
function look_up!(window::Window)
    getfield(window, :window) == C_NULL && return window
    frames = window.frames
    state = window.state[] = look(window.window)
    state.has_new_size == 0 || (window.refreshed = true)
    ## The library also draws by itself, for example when another window no longer covers this one.
    state.is_drawn != 0 && state.frames != frames && end_rest!(window)
    state.is_open != 0 && state.has_events == 0 && state.has_new_size == 0 && state.has_failed == 0 || end_rest!(window)
    (state.is_open == 0 || state.waits == 0) && notify_clock(window.clock)
    return window
end

function Base.getproperty(window::Window, name::Symbol)
    name in (:width, :height, :scale, :screen, :native) && return getproperty(getfield(window, :state)[], name)
    name === :frames && return getfield(window, :state)[].frames
    name in (:is_minimized, :is_hovered, :is_drawn, :has_failed, :waits, :is_bgra) && return getproperty(getfield(window, :state)[], name) != 0
    return getfield(window, name)
end
Base.isopen(window::Window) = window.window != C_NULL && window.state[].is_open != 0
Base.size(window::Window) = (window.width, window.height)

"Show a figure in the window, or nothing."
function show!(window::Window, figure::Union{Nothing, Figure})
    app, shown = Desktop.app().app, isnothing(figure) ? C_NULL : figure.figure
    ## The library may draw either figure until the call returns, so Julia keeps both. If the call throws, the library has the new one.
    before = window.figure
    window.figure = figure
    GC.@preserve before @viewer viewer_show(app::Address, window.window::Address, shown::Address)::Cvoid
    return
end
"Give the window a new size in points. `events!` tells when it has it."
function Base.resize!(window::Window, width, height)
    app = Desktop.app().app
    @viewer viewer_resize_window(app::Address, window.window::Address, width::UInt32, height::UInt32)::Cvoid
    return window
end
function title!(window::Window, title)
    app = Desktop.app().app
    return @viewer viewer_title(app::Address, window.window::Address, title::Cstring)::Cvoid
end
"Move the window to a place on the screen. Wayland allows no program to do that."
function place!(window::Window, x, y)
    app = Desktop.app().app
    return @viewer viewer_place_window(app::Address, window.window::Address, x::Int32, y::Int32)::Cvoid
end
"Do what happens when the user closes the window."
function ask_to_close(window::Window)
    app = Desktop.app().app
    return @viewer viewer_ask_to_close(app::Address, window.window::Address)::Cvoid
end
function Base.close(window::Window)
    address = window.window
    address == C_NULL && return
    delete!(WINDOWS, address)
    window.window, window.figure = C_NULL, nothing
    notify_clock(window.clock)
    end_rest!(window)
    release_link!(window.clock)
    app = Desktop.app().app
    @viewer viewer_close_window(app::Address, address::Address)::Cvoid
    return
end

# ## What the user did

# An event as the library writes it: see `Event` in `src/host/window.jl`.
struct GivenEvent
    kind::Int
    code::Int
    x::Float64
    y::Float64
    text::Ptr{UInt8}
end
const PHASES = (:wheel, :started, :moved, :ended)
# The meaning of an event, by its kind.
const MEANINGS = (
    event -> Resized(event.x, event.y), event -> Moved(event.x, event.y), event -> ButtonPressed(event.code, event.x == 1), event -> KeyPressed(event.code, event.x),
    event -> Typed(Char(event.code)), event -> Entered(event.code == 1), event -> Focused(event.code == 1), event -> Dropped(paths(event)),
    event -> Scrolled(event.x, event.y, PHASES[event.code + 1]), event -> Pinched(event.x),
    event -> Shifted(event.code, event.x, event.y), event -> Zoomed(event.code, event.x, event.y), event -> Composed(Char(event.code)))
function paths(event)
    text = unsafe_string(event.text, event.code)
    @viewer viewer_let_go(event.text::Ptr{UInt8})::Cvoid
    return String.(split(text, '\0'; keepempty = false))
end

"What the user did in `window` since the last call."
function events!(window::Window)
    events = splice!(window.added, eachindex(window.added))
    window.window == C_NULL && return events
    given = Vector{GivenEvent}(undef, 64)
    while true
        count = @viewer viewer_events(window.window::Address, given::Ptr{GivenEvent}, length(given)::UInt32)::UInt32
        append!(events, (MEANINGS[event.kind](event) for event in view(given, 1:Int(count))))
        count < length(given) && return events
    end
end
"Add an event. Only Julia's main thread may call it."
note!(window::Window, event::Event) = (push!(window.added, event); end_rest!(window))

"""
Take the input that doesn't come through the viewer's thread, for all windows, and look at them. Only Julia's main thread may call it.
"""
function take_input!()
    if !WINDOWS_HAVE_THREAD && !isempty(WINDOWS)
        app = Desktop.app().app
        ## GLFW calls Julia here.
        @ccall $(Libdl.dlsym(LIBRARY(), :viewer_poll))(app::Address)::Cvoid
    end
    read_scrolls!()
    foreach(read_composed!, collect(values(WINDOWS)))
    foreach(look_up!, collect(values(WINDOWS)))
    return
end

"""
    start_on_main_thread(f)

Start `f`, a function or a task, on Julia's main thread, where the user's code runs. It waits while that code computes.
"""
start_on_main_thread(f) = start_on_main_thread(Task(f))
function start_on_main_thread(task::Task)
    task.sticky = true
    ccall(:jl_set_task_tid, Cint, (Any, Cint), task, 0) == 1 || error("Julia's main thread takes no task")
    return schedule(task)
end

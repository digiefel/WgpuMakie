# # Figures in a browser
#
# A browser, or a webview inside another app, draws a figure with the same core as a window does, compiled to WebAssembly. `web/window.js` is its side of this file:
#
#     Julia                                                               browser
#       │ display: the whole figure ─────────────────────────────────────▶ │ draws it
#       │ ◀─────────────────────────────── receive!: size, mouse, keyboard │
#       │ what changed in the figure, such as the limits of an axis ─────▶ │ draws it again
#       │ ◀───────────────────────── confirm!: it has the first 2 messages │
#
# For Julia, a `WebWindow` is a window of a [`Screen`](@ref). It has no screen whose refreshes could say when to look for changes, so
# a timer does.
#
# A message takes a while to the browser, and its confirmation takes a while back. So Julia sends the next changes before the browser has
# confirmed the ones before:
#
#     Julia   ──1──2──3──4──5──6──7──▶      6 messages are under way when the first confirmation arrives
#     browser ◀─────────────1──2──3──
#
# The fingers of the user move an axis at once in the browser, and Makie's answer follows: see `move.jl` of the core.
#
# If the browser or the connection can't keep up, messages queue, and each confirmation takes longer than for a message that travels alone.
# Then Julia lets fewer messages be under way, so that what shows stays close to what the user does (see `confirm!`).

"A figure in a browser: `send` gets the bytes of each message for it."
mutable struct WebWindow
    const send::Any
    # Its size in pixels, and how many of them a point has.
    width::Int
    height::Int
    scale::Float64
    # What the user did since the last look, from any task, under `lock`.
    const events::Vector{Desktop.Event}
    # The number of the last step of the fingers in `events`, and of the last one that Makie took.
    steps::Int
    taken::Int
    const lock::ReentrantLock
    # The number of messages that `send` got, and of those that the browser has drawn.
    sent::Int
    drawn::Int
    # When Julia sent each message that the browser has not drawn yet, oldest first, and whether it was the only one under way.
    const under_way::Vector{Tuple{Float64, Bool}}
    # How many messages can be under way, and the seconds until the confirmation of one that travels alone.
    allowed::Int
    alone::Float64
    # Whether Julia should look for changes, and what wakes the task that does.
    refreshed::Bool
    const look::Base.Event
    timer::Union{Nothing, Timer}
    # Whether the user asked the browser or the system for less motion.
    is_calm::Bool
end
# It has no size until it opens.
WebWindow(send, width = 0, height = 0) = WebWindow(send, width, height, 1.0, Desktop.Event[], 0, 0, ReentrantLock(), 0, 0, Tuple{Float64, Bool}[], 1, Inf, false, Base.Event(true), nothing, false)

"""
How many times per second a figure in a browser gets a tick for its animations, and its changes are sent if it has any. Makie says when something
changes, and the changes wait for the next of these moments, so that many at once make one message.
"""
const WEB_RATE = 60

function Base.getproperty(window::WebWindow, name::Symbol)
    name === :is_drawn && return window.drawn >= window.sent
    ## JavaScript tells the developer about a failure, in the console of the browser.
    name === :has_failed && return false
    return getfield(window, name)
end
Base.isopen(window::WebWindow) = !isnothing(window.timer)
# Changes wait while enough messages are under way. So a slow browser skips frames.
function look_again!(window::WebWindow)
    @lock(window.lock, length(window.under_way) < window.allowed) || return
    window.refreshed = true
    notify(window.look)
    return
end
open!(window::WebWindow) = (window.timer = Timer(_ -> look_again!(window), 0; interval = 1 / WEB_RATE); window)
function Base.close(window::WebWindow)
    isnothing(window.timer) || close(window.timer)
    window.timer = nothing
    notify(window.look)
    return
end
# The webpage chooses the size of the figure.
Base.resize!(window::WebWindow, width, height) = window
# The next figure takes the size that the browser gave to the one before.
fit!(window::WebWindow, screen, scene) = (@lock window.lock push!(window.events, Desktop.Resized(window.width, window.height)); nothing)
wants_less_motion(window::WebWindow) = window.is_calm
function Desktop.events!(window::WebWindow)
    return @lock window.lock begin
        window.taken = window.steps
        splice!(window.events, eachindex(window.events))
    end
end

"The figure in a browser. An empty description makes the browser forget the one before."
mutable struct WebFigure
    const window::WebWindow
    # The text that is selected where the user types, as the browser knows it, or nothing if the user doesn't type.
    selected::Union{Nothing, String}
end
function new_drawing(window::WebWindow)
    window.sent > 0 && send!(window, UInt8[0, 0, 0, 0])
    return WebFigure(window, nothing)
end
Base.close(::WebFigure) = nothing
Desktop.show!(::WebWindow, figure) = nothing
wake(::WebWindow) = nothing
wake(::Desktop.Window) = Desktop.wake()
Desktop.tell!(figure::WebFigure, bytes, arrays; last) = send!(figure.window, with_arrays(view(bytes, 1:last), arrays))
# Four zeros in place of the messages, then 1 if the user types and 0 otherwise, and the selected text, as `typing.js` reads them.
function tell_typing!(window::WebWindow, figure::WebFigure, selected)
    figure.selected == selected && return
    figure.selected = selected
    return send!(window, [zeros(UInt8, 4); !isnothing(selected); codeunits(something(selected, ""))])
end
tell_typing!(::Union{Nothing, Desktop.Window}, _, _) = nothing
# If `send` fails, for example because the connection is gone, the `WebWindow` is closed. The figures in other browsers and windows go on.
function send!(window::WebWindow, bytes)
    isopen(window) || return
    @lock window.lock begin
        window.sent += 1
        push!(window.under_way, (time(), isempty(window.under_way)))
    end
    try
        ## `send` can be newer than the task that shows the figures.
        Base.invokelatest(window.send, bytes)
    catch error
        @error "Failed to send a figure to the browser, so the figure is closed" exception = (error, catch_backtrace())
        close(window)
    end
    return
end

# ## The messages of the browser

# An event has 4 numbers of 64 bits: its kind, a code, x and y. The kinds are those of a window (`MEANINGS` in `window.jl`), except for
# files, and 0, which gives the pixels of a point, and whether the user wants less motion.
const WEB_EVENTS = (1:7..., 9:12...)
# The kind of the entry after the steps of the fingers, whose code is the number of the last one: see `move.jl` of the core.
const STEPS = 13
function receive!(window::WebWindow, bytes::AbstractVector{UInt8})
    numbers = reinterpret(Float64, collect(bytes))
    @lock window.lock for i in 1:4:(length(numbers) - 3)
        kind, code = round(Int, numbers[i]), round(Int, numbers[i + 1])
        if kind == 0
            window.scale, window.is_calm = numbers[i + 2], numbers[i + 3] == 1
        elseif kind == STEPS
            window.steps = code
        elseif kind in WEB_EVENTS
            event = Desktop.MEANINGS[kind](Desktop.GivenEvent(kind, code, numbers[i + 2], numbers[i + 3], C_NULL))
            event isa Desktop.Resized && ((window.width, window.height) = (event.width, event.height))
            ## A closed screen keeps only the size, for its next figure.
            isopen(window) && push!(window.events, event)
        end
    end
    look_again!(window)
    return
end
# The browser has drawn the first `count` messages. If they took hardly longer than a message that travels alone, one more can be under way
# for each. Otherwise some waited for others, and half as many can be under way.
function confirm!(window::WebWindow, count::Integer; now = time())
    @lock window.lock begin
        window.drawn = max(window.drawn, Int(count))
        while length(window.under_way) > max(window.sent - window.drawn, 0)
            sent, is_alone = popfirst!(window.under_way)
            ## A message that travels alone can be slow by chance, for example because the computer is busy. Then the next faster one,
            ## alone or with others, tells the time better.
            window.alone = is_alone ? now - sent : min(window.alone, now - sent)
            waited = now - sent > 1.25 * window.alone + 2 / WEB_RATE
            window.allowed = waited ? max(window.allowed ÷ 2, 1) : min(window.allowed + 1, WEB_RATE)
        end
    end
    look_again!(window)
    return
end

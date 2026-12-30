# # Figures in a browser
#
# A browser, or a webview inside another app, draws a figure with the same core as a window does, compiled to WebAssembly. `web/page.js` is its side of this file:
#
#     Julia                                                               browser
#       │ display: the whole figure ─────────────────────────────────────▶ │ draws it
#       │ ◀─────────────────────────────── receive!: size, mouse, keyboard │
#       │ what changed in the figure, such as the limits of an axis ─────▶ │ draws it again
#       │ ◀───────────────────────── confirm!: it has the first 2 messages │
#
# For Julia, a `Page` is a window of a [`Screen`](@ref). It has no screen whose refreshes could say when to look for changes, so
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
mutable struct Page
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
Page(send, width = 0, height = 0) = Page(send, width, height, 1.0, Desktop.Event[], 0, 0, ReentrantLock(), 0, 0, Tuple{Float64, Bool}[], 1, Inf, false, Base.Event(true), nothing, false)

"The times per second that Julia looks for changes of a figure in a browser."
const PAGE_RATE = 60

function Base.getproperty(page::Page, name::Symbol)
    name === :is_drawn && return page.drawn >= page.sent
    ## JavaScript tells the developer about a failure, in the console of the browser.
    name === :has_failed && return false
    return getfield(page, name)
end
Base.isopen(page::Page) = !isnothing(page.timer)
# Changes wait while enough messages are under way. So a slow browser skips frames.
function look_again!(page::Page)
    @lock(page.lock, length(page.under_way) < page.allowed) || return
    page.refreshed = true
    notify(page.look)
    return
end
open!(page::Page) = (page.timer = Timer(_ -> look_again!(page), 0; interval = 1 / PAGE_RATE); page)
function Base.close(page::Page)
    isnothing(page.timer) || close(page.timer)
    page.timer = nothing
    notify(page.look)
    return
end
# The webpage chooses the size of the figure.
Base.resize!(page::Page, width, height) = page
# The next figure takes the size that the browser gave to the one before.
fit!(page::Page, screen, scene) = (@lock page.lock push!(page.events, Desktop.Resized(page.width, page.height)); nothing)
wants_less_motion(page::Page) = page.is_calm
function Desktop.events!(page::Page)
    return @lock page.lock begin
        page.taken = page.steps
        splice!(page.events, eachindex(page.events))
    end
end

"The figure in a browser. An empty description makes the browser forget the one before."
mutable struct PageFigure
    const page::Page
    # The last message about where the user types.
    cursor::Vector{UInt8}
end
function new_drawing(page::Page)
    page.sent > 0 && send!(page, UInt8[0, 0, 0, 0])
    return PageFigure(page, UInt8[])
end
Base.close(::PageFigure) = nothing
Desktop.show!(::Page, figure) = nothing
wake(::Page) = nothing
wake(::Desktop.Window) = Desktop.wake()
Desktop.tell!(figure::PageFigure, bytes, arrays; last) = send!(figure.page, with_arrays(view(bytes, 1:last), arrays))
# Four zeros in place of the messages, then the place of the cursor, its height and the selected text, as `typing.js` reads them. A cursor without a height says
# that the user types nowhere.
function tell_cursor!(page::Page, figure::PageFigure, cursor)
    isnothing(cursor) && isempty(figure.cursor) && return
    numbers, selected = isnothing(cursor) ? (zeros(Float32, 3), "") : (Float32[cursor.place..., cursor.height], cursor.selected)
    message = [zeros(UInt8, 4); reinterpret(UInt8, htol.(numbers)); codeunits(selected)]
    message == figure.cursor && return
    figure.cursor = message
    return send!(page, message)
end
# If `send` fails, for example because the connection is gone, the `Page` is closed. The figures in other browsers and windows go on.
function send!(page::Page, bytes)
    isopen(page) || return
    @lock page.lock begin
        page.sent += 1
        push!(page.under_way, (time(), isempty(page.under_way)))
    end
    try
        ## `send` can be newer than the task that shows the figures.
        Base.invokelatest(page.send, bytes)
    catch error
        @error "Failed to send a figure to the browser, so the figure is closed" exception = (error, catch_backtrace())
        close(page)
    end
    return
end

# ## The messages of the browser

# An event has 4 numbers of 64 bits: its kind, a code, x and y. The kinds are those of a window (`MEANINGS` in `window.jl`), except for
# files, and 0, which gives the pixels of a point, and whether the user wants less motion.
const PAGE_EVENTS = (1:7..., 9:13...)
# The kind of the entry after the steps of the fingers, whose code is the number of the last one: see `move.jl` of the core.
const STEPS = 14
function receive!(page::Page, bytes::AbstractVector{UInt8})
    numbers = reinterpret(Float64, collect(bytes))
    @lock page.lock for i in 1:4:(length(numbers) - 3)
        kind, code = round(Int, numbers[i]), round(Int, numbers[i + 1])
        if kind == 0
            page.scale, page.is_calm = numbers[i + 2], numbers[i + 3] == 1
        elseif kind == STEPS
            page.steps = code
        elseif kind in PAGE_EVENTS
            event = Desktop.MEANINGS[kind](Desktop.GivenEvent(kind, code, numbers[i + 2], numbers[i + 3], C_NULL))
            event isa Desktop.Resized && ((page.width, page.height) = (event.width, event.height))
            ## A closed screen keeps only the size, for its next figure.
            isopen(page) && push!(page.events, event)
        end
    end
    look_again!(page)
    return
end
# The browser has drawn the first `count` messages. If they took hardly longer than a message that travels alone, one more can be under way
# for each. Otherwise some waited for others, and half as many can be under way.
function confirm!(page::Page, count::Integer; now = time())
    @lock page.lock begin
        page.drawn = max(page.drawn, Int(count))
        while length(page.under_way) > max(page.sent - page.drawn, 0)
            sent, is_alone = popfirst!(page.under_way)
            ## A message that travels alone can be slow by chance, for example because the computer is busy. Then the next faster one,
            ## alone or with others, tells the time better.
            page.alone = is_alone ? now - sent : min(page.alone, now - sent)
            waited = now - sent > 1.25 * page.alone + 2 / PAGE_RATE
            page.allowed = waited ? max(page.allowed ÷ 2, 1) : min(page.allowed + 1, PAGE_RATE)
        end
    end
    look_again!(page)
    return
end

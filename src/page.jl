# # Figures in a web page
#
# A page draws a figure with the same core as a window does, compiled to WebAssembly. `web/page.js` is its side of this file:
#
#     Julia                                                               page
#       │ display_in_client: the whole figure ───────────────────────────▶ │ draws it
#       │ ◀─────────────────────────────── receive!: size, mouse, keyboard │
#       │ what changed in the figure, such as the limits of an axis ─────▶ │ draws it again
#       │ ◀────────────────────────── confirm!: it has the first 2 messages │
#
# For Julia, a page is a window of a [`JuliaScreen`](@ref). It has no screen whose refreshes could say when to look for changes, so
# a timer does.

"The page that shows a figure: `send` gets the bytes of each message for it."
mutable struct Page
    const send::Any
    # Its size in pixels, and how many of them a point has.
    width::Int
    height::Int
    scale::Float64
    # What the user did since the last look, from any task, under `lock`.
    const events::Vector{Desktop.Event}
    const lock::ReentrantLock
    # The number of messages that `send` got, and of those that the page has drawn.
    sent::Int
    drawn::Int
    # Whether Julia should look for changes.
    refreshed::Bool
    timer::Union{Nothing, Timer}
end
Page(send, width, height) = Page(send, width, height, 1.0, Desktop.Event[], ReentrantLock(), 0, 0, false, nothing)

"The times per second that Julia looks for changes of a figure in a page."
const PAGE_RATE = 60

function Base.getproperty(page::Page, name::Symbol)
    name === :is_drawn && return page.drawn >= page.sent
    ## The page tells the developer about a failure, in the console of the browser.
    name === :has_failed && return false
    return getfield(page, name)
end
Base.isopen(page::Page) = !isnothing(page.timer)
# Changes wait until the page has drawn those before. So a slow page skips pictures and never falls behind.
function look_again!(page::Page)
    page.is_drawn || return
    page.refreshed = true
    notify(Desktop.LOOK)
    return
end
open!(page::Page) = (page.timer = Timer(_ -> look_again!(page), 0; interval = 1 / PAGE_RATE); page)
Base.close(page::Page) = (isnothing(page.timer) || close(page.timer); page.timer = nothing; nothing)
# The page chooses its size.
Base.resize!(page::Page, width, height) = page
function Desktop.events!(page::Page)
    return @lock page.lock splice!(page.events, eachindex(page.events))
end

"The figure in a page. An empty description makes the page forget the one before."
struct PageFigure
    page::Page
end
function new_drawing(page::Page)
    page.sent > 0 && send!(page, UInt8[0, 0, 0, 0])
    return PageFigure(page)
end
Base.close(::PageFigure) = nothing
Desktop.show!(::Page, figure) = nothing
wake(::Page) = nothing
wake(::Desktop.Window) = Desktop.wake()
Desktop.tell!(figure::PageFigure, bytes, arrays; last) = send!(figure.page, with_arrays(view(bytes, 1:last), arrays))
# If `send` fails, for example because the connection is gone, the page is closed. The figures in other pages and windows go on.
function send!(page::Page, bytes)
    isopen(page) || return
    page.sent += 1
    try
        ## `send` can be newer than the task that shows the figures.
        Base.invokelatest(page.send, bytes)
    catch error
        @error "Failed to send a figure to its page, so the figure is closed" exception = (error, catch_backtrace())
        close(page)
        notify(Desktop.LOOK)
    end
    return
end

# ## The messages of the page

# An event has 4 numbers of 64 bits: its kind, a code, x and y. The kinds are those of a window (`MEANINGS` in `window.jl`), except for
# files, and 0, which gives the pixels of a point.
const PAGE_EVENTS = (1:7..., 9, 10)
function receive!(page::Page, bytes::AbstractVector{UInt8})
    numbers = reinterpret(Float64, collect(bytes))
    @lock page.lock for i in 1:4:(length(numbers) - 3)
        kind, code = round(Int, numbers[i]), round(Int, numbers[i + 1])
        if kind == 0
            page.scale = numbers[i + 2]
        elseif kind in PAGE_EVENTS
            event = Desktop.MEANINGS[kind](Desktop.GivenEvent(kind, code, numbers[i + 2], numbers[i + 3], C_NULL))
            event isa Desktop.Resized && ((page.width, page.height) = (event.width, event.height))
            push!(page.events, event)
        end
    end
    look_again!(page)
    return
end
function confirm!(page::Page, count::Integer)
    page.drawn = max(page.drawn, Int(count))
    look_again!(page)
    return
end

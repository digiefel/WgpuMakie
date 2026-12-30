# # A figure
#
# A figure has a core, which decides what to draw, and a runner, which draws it with wgpu. Any thread can use a figure and the graphics
# card: each function here takes the lock of the card, does its work and gives the lock back.
#
#     Julia's main thread                       viewer's thread
#        │ tell!(figure, message, arrays)          │
#        │ └─ lock: core, runner ──┐               │
#        │                         └──────────────▶│ lock: draw the figure in its window
#        │ draw!(figure, picture)                  │
#        │ └─ lock: draw, for `save`               │
#
# If wgpu finds a fault, the function returns false, and `faults` of the figure says what it was. If the core finds one, for example a message
# that is no description of a figure, the function does not return: see `escape_fault`.

struct Figure <: Record
    card::At{Card}
    core::At{Core}
    runner::At{Runner}
    region::Region
    faults::Items{UInt8}
    # Whether the window shows the figure as the core knows it, and whether drawing it failed.
    drawn::Bool
    failed::Bool
end

"Make a figure for windows and pictures with the format of `screen`."
function open_figure(card::At{Card}, screen::At{Screen})
    figure = At{Figure}(take(sizeof(Figure)))
    address(figure) == 0 && fault()
    store!(address(figure.region), Region())
    store!(address(figure), Figure(card, open_core(card.largest_buffer, card.mixes_values, isempty(card.shared)), open_runner(card, screen), Region(), Items{UInt8}(figure.region), false, false))
    return figure
end
"Give back all that the figure has. No window may show it any more."
function close_figure!(figure::At{Figure})
    card = figure.card
    lock!(card.lock)
    close_runner!(figure.runner)
    close_core!(figure.core)
    unlock!(card.lock)
    let_go!(figure.region)
    let_go(address(figure))
    return nothing
end

# Take the lock of the card to work on a figure, and give it back. A variable of the library says which figure it is.
function lock_for!(figure::At{Figure})
    lock!(figure.card.lock)
    store!(Address(@exported(viewer_drawing_address)), address(figure))
    return nothing
end
function unlock_for!(figure::At{Figure})
    store!(Address(@exported(viewer_drawing_address)), Address(0))
    unlock!(figure.card.lock)
    return nothing
end

# Run the commands in `list` under the lock. What they draw goes to `screen`.
function run!(figure::At{Figure}, screen::At{Screen}, list::At{Items{UInt32}}, arrays::Address = Address(0), count::Int = 0)
    runner = figure.runner
    runner.screen, runner.arrays, runner.array_count = screen, arrays, count
    works = run!(runner, list.first, list.length)
    works || take_faults!(figure)
    return works
end
# The card says which faults there were. They belong to the figure that was drawn, so that the others go on.
function take_faults!(figure::At{Figure})
    card, faults = figure.card, figure.faults
    lock!(card.faults_lock)
    if isempty(faults)
        count = length(card.faults)
        set_length!(faults, count)
        copy_bytes!(faults.items.first, card.faults.items.first, count)
    end
    empty!(card.faults)
    unlock!(card.faults_lock)
    figure.failed = true
    return nothing
end

"""
Read a message of `bytes` bytes about the figure `state`. `arrays` is the address of `count` [`GivenArray`](@ref)s.
"""
function tell!(figure::At{Figure}, state::Int, message::Address, bytes::Int, arrays::Address, count::Int)
    lock_for!(figure)
    works = run!(figure, At{Screen}(0), read!(figure.core, message, bytes, state).items, arrays, count)
    for i in 0:(count - 1)
        array = load(GivenArray, after(arrays, i * sizeof(GivenArray)))
        width = ViewerCore.wants_points(figure.core, state, array.number % Int)
        width == 0 || read_points!(figure, state, array, width)
    end
    figure.drawn = false
    unlock_for!(figure)
    return works
end

# Show the core the points of a line, a piece at a time.
function read_points!(figure::At{Figure}, state::Int, array::GivenArray, width::Int)
    most = width * ViewerCore.POINTS_AT_ONCE
    spare = array.place == 0 ? piece!(figure.region, most) : Address(0)
    from = 0
    while from < array.count
        size = min(most, array.count - from)
        spare == 0 || copy_piece!(spare, array, from, size)
        ViewerCore.read_points!(figure.core, state, array.number % Int, spare == 0 ? after(array.place, from) : spare, from ÷ width, size ÷ width)
        from += size
    end
    spare == 0 || give_back!(figure.region, spare, most)
    return nothing
end

# Show the core the points that only the graphics card has, before it draws the next frame. This waits for the graphics card, once for each time an animation starts.
# TODO: The window stands still meanwhile. The browser reads the points while the figure goes on.
function read_unread!(figure::At{Figure})
    core, region, most = figure.core, figure.region, 16 * ViewerCore.POINTS_AT_ONCE
    state, number, from = ViewerCore.find_unread!(core)
    while state > 0
        array = core.states[state].arrays[number]
        width = array.bytes ÷ length(array)
        count = min(most, length(array) - from)
        place = piece!(region, width * count)
        works = read_buffer!(figure.card, buffer(figure.runner, array.buffer), width * count, place, width * from)
        works && ViewerCore.read_unread!(core, state, number, place, count)
        give_back!(region, place, width * count)
        if !works
            take_faults!(figure)
            return nothing
        end
        state, number, from = ViewerCore.find_unread!(core)
    end
    return nothing
end

"Give back the textures of the figure. The next frame makes them again."
function rest!(figure::At{Figure})
    lock_for!(figure)
    run!(figure, At{Screen}(0), drop_frame!(figure.core, false).items)
    ## wgpu frees the memory of a texture when it looks at what the graphics card has finished, and without a next frame it wouldn't look.
    C.wgpuDevicePoll(figure.card.device, 0x00000000, C_NULL)
    unlock_for!(figure)
    return nothing
end

"Draw a moment between two states of the figure, as `draw_between!` of the core does."
function draw!(figure::At{Figure}, screen::At{Screen}, first::Int, second::Int, moment::Float32, px::Float32)
    lock_for!(figure)
    read_unread!(figure)
    works = run!(figure, screen, draw_between!(figure.core, first, second, moment, screen.width, screen.height, px).items)
    unlock_for!(figure)
    return works
end

"Draw the figure at the time `now`, in seconds from any start: see `draw_now!` of the core."
function ViewerCore.draw_now!(figure::At{Figure}, screen::At{Screen}, now::Float64, px::Float32)
    lock_for!(figure)
    read_unread!(figure)
    works = run!(figure, screen, ViewerCore.draw_now!(figure.core, now, screen.width, screen.height, px).items)
    unlock_for!(figure)
    return works
end

"""
Copy the numbers of the plots and of their pieces in the rectangle `area` of the figure to the address `to`: see `draw_numbers!` of the core.
"""
function copy_numbers!(figure::At{Figure}, width::Int, height::Int, px::Float32, area::NTuple{4, Int}, to::Address)
    lock_for!(figure)
    works = run!(figure, At{Screen}(0), draw_numbers!(figure.core, width, height, px, area).items)
    if works
        works = read_pixels!(figure.card, texture(figure.runner, ViewerCore.PIECE_NUMBERS).handle, 8, area[1], area[2], area[3], area[4], to)
        works || take_faults!(figure)
    end
    unlock_for!(figure)
    return works
end

"""
Find the box around a part of a plot in the last frame, and copy the words that say what it is to the address `to`: see `find_limits!` of the core.
"""
function copy_limits!(figure::At{Figure}, plot::Int, left::Float32, right::Float32, to::Address)
    lock_for!(figure)
    core = figure.core
    works = run!(figure, At{Screen}(0), find_limits!(core, 1, plot, left, right, core.size..., core.px, core.corner).items)
    if works
        works = read_buffer!(figure.card, buffer(figure.runner, ViewerCore.LIMITS_FOUND), 4ViewerCore.LIMITS_WORDS, to)
        works || take_faults!(figure)
    end
    unlock_for!(figure)
    return works
end

"Run any commands of the core, whose `count` words are at the address `words`."
function run_words!(figure::At{Figure}, screen::At{Screen}, words::Address, count::Int, arrays::Address, array_count::Int)
    lock_for!(figure)
    runner = figure.runner
    runner.screen, runner.arrays, runner.array_count = screen, arrays, array_count
    works = run!(runner, words, count)
    works || take_faults!(figure)
    unlock_for!(figure)
    return works
end

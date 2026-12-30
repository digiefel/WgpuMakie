# # Animations
#
# Most arrays of a figure are data from the program. An *animation* is a part of the figure whose arrays the graphics card computes: at each
# refresh of the screen, a shader makes the next values from the present ones. The core only says which shaders run, so an animation of a
# million particles costs it as little as one of ten, and it goes on while the program does something else.
#
# This animation has a fluid, in 512 x 256 cells, that carries a million particles. The particles are the points of a plot:
#
#     put array         number 7    1,000,000 positions
#     put array         number 8    512 x 256 cells
#     put plot          number 3    kind shapes    position = array 7
#     put animation     number 1    arrays [7, 8]    rate 60    parameters …
#                       programs: 1 reads cells, writes cells    2 reads positions and cells, writes positions
#                       steps [1, 1, 1, 1, 2]
#
# A shader can't change an array that it reads, because other pieces still need the old values. So each array that a program writes has a second
# buffer, its *spare*. The program writes the spare, and then the two change places. The plots use the array as always, and get the new buffer
# with their next frame:
#
#                      program 1         program 1         program 2
#     cells        A ───────────▶ B  ───────────▶ A
#     positions    C ───────────────────────────────────────────────▶ D ──▶ the plot draws D
#
# A program can also add to the entries of an array, many pieces to the same entry, for example to count the particles in each cell. For this it
# has the array itself and not the spare, and needs no order among the pieces.
#
# The animation runs by the time that the host tells with each frame, as transitions do. While a transition plays, the
# kept figure still needs its buffers, so an array that both figures have gets another one, as when a message changes it. The transition then
# goes from the values that the array had to those that the animation gives it meanwhile.

# The most rounds for one frame. A graphics card that can't keep up shows a slower animation, and not ever fewer frames.
const MOST_ROUNDS = 4
# The pieces that a shader computes together, and the most of such groups in a row: see `WgpuMakieWebGPUExt`.
const TOGETHER_PIECES, MOST_GROUPS = 64, 1024

# ## Reading

@noinline function read_animation!(core::At{Core}, r::At{Reader}, count::Int)
    figure = core.figure
    skip!(r)
    number = whole!(r)
    check_number(r, figure.animations, number)
    while length(figure.animations) < number
        region = figure.region
        push!(figure.animations, new!(region, Animation(false, 0, Items{AnimatedArray}(region), Items{Program}(region), Items{Int}(region), Items{Int}(region),
            Items{UInt32}(region), new_id!(core), true, new_id!(core), -1, 0, 0, false, true)))
    end
    animation = figure.animations[number]
    animation.exists && remove_animation!(core, number)
    animation.exists, animation.last, animation.due, animation.rounds, animation.can_repeat = true, -1, 0, 0, true
    for _ in 2:count
        field = name!(r)
        if field == name"rate"
            animation.rate = number!(r)
        elseif field == name"parameters"
            read_parameters!(core, animation, r)
        elseif field == name"arrays"
            for _ in 1:list!(r)
                push!(animation.arrays, AnimatedArray(whole!(r), 0, 0))
            end
        elseif field == name"programs"
            for _ in 1:list!(r)
                read_program!(core, animation, r)
            end
        elseif field == name"start"
            read_order!(animation.start, r)
        elseif field == name"steps"
            read_order!(animation.steps, r)
        else
            skip!(r)
        end
    end
    return nothing
end
function read_order!(order::List{Int}, r::At{Reader})
    for _ in 1:list!(r)
        push!(order, whole!(r))
    end
    return nothing
end
@noinline function read_parameters!(core::At{Core}, animation::At{Animation}, r::At{Reader})
    before = length(animation.parameters)
    read_words!(animation.parameters, r)
    ## A uniform buffer has rows of 4 words, and can't be empty.
    while length(animation.parameters) & 3 != 0 || isempty(animation.parameters)
        push!(animation.parameters, 0)
    end
    length(animation.parameters) == before || buffer!(core.commands, animation.uniform, 4 * length(animation.parameters), UNIFORM)
    animation.changed = true
    animation.rounds > 0 && (animation.can_repeat = false)
    return nothing
end

# The fields of a program come in this order: `reads`, `writes`, `adds`, `over` and `text`.
function read_program!(core::At{Core}, animation::At{Animation}, r::At{Reader})
    map!(r)
    skip!(r)
    reads = whole!(r) % UInt32
    skip!(r)
    writes = whole!(r) % UInt32
    skip!(r)
    adds = whole!(r) % UInt32
    skip!(r)
    over = whole!(r)
    skip!(r)
    pipeline = read_shader!(core, r, mixed(mixed(mixed(NO_LETTERS, UInt64(reads)), UInt64(writes)), UInt64(adds)), count_ones(reads), count_ones(writes) + count_ones(adds))
    push!(animation.programs, Program(pipeline, reads, writes, adds, over))
    return nothing
end
# Read a text into `letters`, and return a number made from `key` and the text.
function read_text!(letters::List{UInt8}, r::At{Reader}, key::UInt64 = NO_LETTERS)
    count = bytes!(r)
    text = r.at
    pass!(r, count)
    copy_bytes!(place_of(set_length!(letters, count), 1), text, count)
    for letter in letters
        key = add_letter(key, letter)
    end
    return key
end
function read_words!(words::List{UInt32}, r::At{Reader})
    empty!(words)
    for _ in 1:list!(r)
        push!(words, whole!(r) % UInt32)
    end
    return nothing
end
# Read the text of a shader that computes. It has a uniform, `reads` arrays that it only reads, and then `writes` others. `key` differs for shaders
# with the same text and other arrays. Returns the pipeline.
function read_shader!(core::At{Core}, r::At{Reader}, key::UInt64, reads::Int, writes::Int)
    code = core.shader
    key = read_text!(code, r, key)
    known = find(core.pipelines, key)
    if known == 0
        bindings = empty!(core.bindings)
        push!(bindings, Binding(READS_UNIFORM, COMPUTING))
        for _ in 1:reads
            push!(bindings, Binding(READS_BUFFER, COMPUTING))
        end
        for _ in 1:writes
            push!(bindings, Binding(WRITES_BUFFER, COMPUTING))
        end
        known = Int(new_id!(core))
        put!(core.pipelines, key, known)
        compute_pipeline!(core.commands, known % UInt32, code, bindings)
    end
    return known % UInt32
end

@noinline function remove_animation!(core::At{Core}, number::Int)
    animation = core.figure.animations[number]
    animation.exists || return nothing
    animation.exists = false
    for array in animation.arrays
        array.spare == 0 || drop_buffer!(core.commands, array.spare)
    end
    animation.rounds > 0 && drop_group!(core.commands, animation.group)
    isempty(animation.parameters) || drop_buffer!(core.commands, animation.uniform)
    foreach(empty!, (animation.arrays, animation.programs, animation.start, animation.steps, animation.parameters))
    return nothing
end

# ## Running

"Whether the figure has an animation or a painter, so that the next frame is another one although no message came."
is_animated(core::At{Core}) = !isempty(core.states) && is_animated(core.states[1])
function is_animated(figure::At{Figure})
    for animation in figure.animations
        animation.exists && return true
    end
    return has_painter(figure)
end

# Bring the animations of a figure to the time `now`.
@noinline function advance!(core::At{Core}, figure::At{Figure}, now::Float64)
    foreach(animation -> (animation.starts = false), figure.animations)
    for animation in figure.animations
        animation.exists || continue
        animation.last >= 0 && (animation.due += max(now - animation.last, 0.0) * animation.rate)
        animation.last = now
        ## A frame of the transition needs the first values at once.
        animation.rounds == 0 && is_playing(core) && start_animation!(core, figure, animation)
        ## The time between two refreshes is never quite the same. With a part of a round to spare, a screen with 60 refreshes per second still
        ## gets one round for each, and not none and then two.
        rounds = unsafe_trunc(Int, min(animation.due + 0.3, Float64(MOST_ROUNDS)))
        rounds > 0 || continue
        animation.due = rounds == MOST_ROUNDS ? 0.0 : animation.due - rounds
        compute!(core.commands)
        if animation.rounds == 0
            start_animation!(core, figure, animation)
            drop_spares!(core, animation)
        end
        for _ in 1:rounds
            run!(core, figure, animation, animation.steps)
        end
        animation.rounds += rounds
    end
    return nothing
end
# Until the first round, each frame computes the first values anew: the host may not have had the shaders for the frame before.
@noinline function start_animations!(core::At{Core}, figure::At{Figure})
    foreach(animation -> (animation.starts = false), figure.animations)
    for animation in figure.animations
        animation.exists && animation.rounds == 0 && start_animation!(core, figure, animation)
    end
    return nothing
end
function start_animation!(core::At{Core}, figure::At{Figure}, animation::At{Animation})
    isempty(animation.start) && return nothing
    compute!(core.commands)
    for other in figure.animations
        other.exists && other.starts || continue
        share_start!(core, figure, animation, other) && return nothing
        stop_sharing!(core, figure, animation, other)
    end
    run!(core, figure, animation, animation.start)
    animation.starts = true
    return nothing
end

# The line and the markers of a `scatterlines!` have an animation each, and both compute the same points. If the programs of `start` read only parameters, and
# those are the same too, let the arrays of one use the buffers of the other. Returns whether they do.
function share_start!(core::At{Core}, figure::At{Figure}, animation::At{Animation}, other::At{Animation})
    length(animation.start) == length(other.start) && length(animation.parameters) == length(other.parameters) || return false
    for i in 1:length(animation.parameters)
        animation.parameters[i] == other.parameters[i] || return false
    end
    written = UInt32(0)
    for i in 1:length(animation.start)
        program, same = animation.programs[animation.start[i]], other.programs[other.start[i]]
        program.pipeline == same.pipeline && program.writes == same.writes && program.reads | program.adds | same.reads | same.adds == 0 && program.over == same.over || return false
        written |= program.writes
    end
    written & (written_by_steps(animation) | written_by_steps(other)) == 0 || return false
    for (k, array) in enumerate(animation.arrays)
        is_in(written, k) && figure.arrays[array.number].bytes != figure.arrays[other.arrays[k].number].bytes && return false
    end
    for (k, array) in enumerate(animation.arrays)
        is_in(written, k) || continue
        part, source = figure.arrays[array.number], figure.arrays[other.arrays[k].number]
        part.buffer == source.buffer && continue
        leave_buffer!(core, part)
        part.buffer == 0 || push!(core.unused, part.buffer)
        part.buffer = source.buffer
        part.is_shared = source.is_shared = true
        part.is_first = part.has_copies = part.is_copied = false
        part.made += 1
    end
    return true
end
# The parameters of one of the two can have changed since the frame before.
function stop_sharing!(core::At{Core}, figure::At{Figure}, animation::At{Animation}, other::At{Animation})
    for array in animation.arrays, same in other.arrays
        part = figure.arrays[array.number]
        part.buffer != 0 && part.buffer == figure.arrays[same.number].buffer && leave_buffer!(core, part)
    end
    return nothing
end
function written_by_steps(animation::At{Animation})
    written = UInt32(0)
    for number in animation.steps
        written |= animation.programs[number].writes
    end
    return written
end

# Whether a program that reads no array can write straight into this one, which then needs no spare. Another figure can still need the values that came from
# the host, and so can a transition. Arrays that share a buffer without such values get the same new ones: see `share_start!`.
is_free(part::At{ArrayPart}) = part.buffer != 0 && !part.is_kept && !part.has_copies && !(part.is_shared && part.is_first)

# Run programs one after the other. Each reads what the ones before have written.
function run!(core::At{Core}, figure::At{Figure}, animation::At{Animation}, order::List{Int})
    list = core.commands
    if animation.changed
        animation.changed = false
        write_words!(list, animation.uniform, animation.parameters)
    end
    for number in order
        program, arrays = animation.programs[number], animation.arrays
        resources, pieces = empty!(core.resources), 0
        push!(resources, animation.uniform)
        for (k, array) in enumerate(arrays)
            is_in(program.reads, k) && push!(resources, figure.arrays[array.number].buffer)
        end
        in_place = UInt32(0)
        for k in 1:length(arrays)
            is_in(program.writes, k) || continue
            part = figure.arrays[arrays[k].number]
            pieces = length(part)
            if is_free(part) && program.reads == 0
                in_place |= UInt32(1) << (k - 1)
                push!(resources, part.buffer)
            else
                make_spare!(core, arrays, k, part.bytes)
                push!(resources, arrays[k].spare)
            end
        end
        for (k, array) in enumerate(arrays)
            is_in(program.adds, k) || continue
            push!(resources, figure.arrays[array.number].buffer)
            empty!(figure.arrays[array.number].blocks)
            empty!(figure.arrays[array.number].boxes)
        end
        program.over == 0 || (pieces = length(figure.arrays[arrays[program.over].number]))
        pieces == 0 && continue
        group!(list, animation.group, program.pipeline, resources)
        groups = cld(pieces, TOGETHER_PIECES)
        dispatch!(list, program.pipeline, animation.group, min(groups, MOST_GROUPS), cld(groups, MOST_GROUPS))
        for k in 1:length(arrays)
            is_in(program.writes, k) || continue
            array, part = arrays[k], figure.arrays[arrays[k].number]
            ## Only the graphics card knows the new values.
            empty!(part.blocks)
            empty!(part.boxes)
            if is_in(in_place, k)
                part.given += 1
                part.is_first = part.is_copied = false
                continue
            end
            old = part.is_kept || part.is_shared ? UInt32(0) : part.buffer
            leave_buffer!(core, part)
            ## No shader may write into a buffer with two copies.
            if old != 0 && part.has_copies
                push!(core.unused, old)
                old = UInt32(0)
            end
            part.is_first = part.has_copies = false
            arrays[k] = AnimatedArray(array.number, old, array.bytes)
            part.buffer = array.spare
            part.made += 1
            part.is_copied = false
        end
    end
    return nothing
end
# The programs of `start` don't run again. Drop the spares that only they wrote, which can be as large as the data of the plot.
function drop_spares!(core::At{Core}, animation::At{Animation})
    written = written_by_steps(animation)
    for (k, array) in enumerate(animation.arrays)
        (array.spare == 0 || is_in(written, k)) && continue
        push!(core.unused, array.spare)
        animation.arrays[k] = AnimatedArray(array.number, 0, 0)
    end
    return nothing
end
# Between two rounds a spare holds nothing that anyone needs, and the next round makes it again.
function drop_spares!(core::At{Core}, figure::At{Figure})
    for animation in figure.animations, (k, array) in enumerate(animation.arrays)
        array.spare == 0 && continue
        drop_buffer!(core.commands, array.spare)
        animation.arrays[k] = AnimatedArray(array.number, 0, 0)
    end
    return nothing
end
is_in(bits::UInt32, k::Int) = bits >> (k - 1) & 1 != 0

# Give back the arrays that only the programs of `start` write, if these read nothing but parameters. The next frame computes them again. Then ten million
# points of a figure that nobody sees take no memory.
function drop_computed!(core::At{Core}, figure::At{Figure})
    for animation in figure.animations
        animation.exists && animation.rounds > 0 && animation.can_repeat || continue
        written, reads = UInt32(0), UInt32(0)
        for number in animation.start
            program = animation.programs[number]
            written |= program.writes
            reads |= program.reads | program.adds
        end
        written != 0 && reads == 0 && written & written_by_steps(animation) == 0 || continue
        for (k, array) in enumerate(animation.arrays)
            is_in(written, k) || continue
            part = figure.arrays[array.number]
            leave_buffer!(core, part)
            part.buffer == 0 || drop_buffer!(core.commands, part.buffer)
            part.buffer = 0
            part.is_first = part.has_copies = part.is_copied = false
            part.made += 1
        end
        animation.rounds = 0
    end
    return nothing
end
function make_spare!(core::At{Core}, arrays::List{AnimatedArray}, k::Int, bytes::Int)
    array = arrays[k]
    array.spare != 0 && array.bytes == bytes && return nothing
    spare = array.spare == 0 ? new_id!(core) : array.spare
    buffer!(core.commands, spare, max(bytes, 4), STORAGE | INDEX | READ_BACK)
    arrays[k] = AnimatedArray(array.number, spare, bytes)
    return nothing
end

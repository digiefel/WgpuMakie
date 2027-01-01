# What the core tells the graphics card, as a list of commands. They have the shape of WebGPU, the graphics
# interface of browsers, so that a host only has to pass each one on. This list draws a triangle:
#
#     pipeline!(list, 1, shader; …)      make pipeline 1 from the text of a shader
#     buffer!(list, 1, 48, STORAGE)      make buffer 1, of 48 bytes
#     write!(list, 1, 0, corners)        fill it with the corners
#     group!(list, 1, 1, 1)              make group 1: the buffers that pipeline 1 reads
#     render!(list, SCREEN; …)           start to draw on the screen
#     draw!(list, 1, 1, 3)               draw 3 corners with pipeline 1 and group 1
#     finish!(list)                      end the frame
#
# The core chooses the ids of buffers, textures, pipelines and groups. An id that is used again stands for the
# new thing from then on.
#
# In memory, a command is a row of 32-bit words, the lowest byte first: its operation, the number of words after
# this one, and its arguments.
#
#     ┌─────────────┬───────┬────────┬─────────────┬────────────────┐
#     │ BUFFER      │ 3     │ id 1   │ 48 bytes    │ usage STORAGE  │
#     └─────────────┴───────┴────────┴─────────────┴────────────────┘

@enum Operation::UInt32 begin
    BUFFER = 1
    WRITE
    FILL
    CLEAR
    COPY
    DROP_BUFFER
    TEXTURE
    DROP_TEXTURE
    RENDER_PIPELINE
    COMPUTE_PIPELINE
    GROUP
    DROP_GROUP
    COMPUTE
    DISPATCH
    DISPATCH_INDIRECT
    RENDER
    VIEWPORT
    START_RUN
    DRAW
    DRAW_INDEXED
    DRAW_INDIRECT
    DRAW_INDEXED_INDIRECT
    FINISH
end

# The core writes into a list in its own memory, and code in a Julia session, such as a test, into `Commands`.

"""
    Commands()

A list of commands in a Julia session, for the host. `empty!` it to write the next one over it.
"""
struct Commands
    words::Vector{UInt32}
end
Commands() = Commands(UInt32[])
Base.empty!(list::Commands) = (empty!(list.words); list)
Base.isempty(list::Commands) = isempty(list.words)
Base.length(list::Commands) = length(list.words)
Base.push!(list::Commands, word::UInt32) = push!(list.words, word)
add!(list::Commands, words::NTuple{N, UInt32}) where {N} = (append!(list.words, words); nothing)
Base.setindex!(list::Commands, word::UInt32, i::Int) = list.words[i] = word

word(value::Union{Float32, Enum}) = reinterpret(UInt32, value)
word(value::Union{Bool, Integer}) = value % UInt32
word!(list, value) = (push!(list, word(value)); nothing)
# Write all values at once, those of tuples inside the tuple too, so that the list needs room only once.
word!(list, values::Tuple) = add!(list, words(values))
@generated function words(values::Tuple)
    all = []
    function collect!(place, type)
        type <: Tuple || return push!(all, :(word($place)))
        for i in 1:fieldcount(type)
            collect!(:($place[$i]), fieldtype(type, i))
        end
    end
    collect!(:values, values)
    return :(($(all...),))
end

# Bytes, after their number, filled up to whole words.
function bytes!(list, bytes)
    count = length(bytes)
    word!(list, count)
    for first in 1:4:count
        word = 0x00000000
        for k in 0:min(3, count - first)
            word |= UInt32(bytes[first + k]) << 8k
        end
        word!(list, word)
    end
    return nothing
end

@noinline function bytes!(list::List{UInt32}, bytes::List{UInt8})
    count, start = length(bytes), length(list) + 1
    word!(list, count)
    set_length!(list, start + cld(count, 4))
    count == 0 || (list[length(list)] = 0)
    copy_bytes!(place_of(list, start + 1), place_of(bytes, 1), count)
    return nothing
end

# Write a command with `arguments`. `rest` writes the arguments of which there can be many.
@inline function command!(rest, list, operation::Operation, arguments::Tuple)
    at = length(list) + 2
    word!(list, (operation, 0, arguments))
    rest()
    list[at] = (length(list) - at) % UInt32
    return nothing
end
@inline command!(list, operation::Operation, arguments...) = command!(() -> nothing, list, operation, arguments)

# Fixed-arity command writers for `List{UInt32}` avoid inlining `set_length!` and tuple unrolling at every call site.
@inline function emit_header!(list::List{UInt32}, op::Operation, count::Int)
    at = length(list)
    set_length!(list, at + 2 + count)
    list[at + 1] = word(op)
    list[at + 2] = count % UInt32
    return at + 2
end
@noinline function emit!(list::List{UInt32}, op::Operation)
    emit_header!(list, op, 0)
    return nothing
end
@noinline function emit!(list::List{UInt32}, op::Operation, a::UInt32)
    at = emit_header!(list, op, 1)
    list[at + 1] = a
    return nothing
end
@noinline function emit!(list::List{UInt32}, op::Operation, a::UInt32, b::UInt32)
    at = emit_header!(list, op, 2)
    list[at + 1] = a
    list[at + 2] = b
    return nothing
end
@noinline function emit!(list::List{UInt32}, op::Operation, a::UInt32, b::UInt32, c::UInt32)
    at = emit_header!(list, op, 3)
    list[at + 1] = a
    list[at + 2] = b
    list[at + 3] = c
    return nothing
end
@noinline function emit!(list::List{UInt32}, op::Operation, a::UInt32, b::UInt32, c::UInt32, d::UInt32)
    at = emit_header!(list, op, 4)
    list[at + 1] = a
    list[at + 2] = b
    list[at + 3] = c
    list[at + 4] = d
    return nothing
end
@noinline function emit!(list::List{UInt32}, op::Operation, a::UInt32, b::UInt32, c::UInt32, d::UInt32, e::UInt32)
    at = emit_header!(list, op, 5)
    list[at + 1] = a
    list[at + 2] = b
    list[at + 3] = c
    list[at + 4] = d
    list[at + 5] = e
    return nothing
end
@noinline function emit!(list::List{UInt32}, op::Operation, a::UInt32, b::UInt32, c::UInt32, d::UInt32, e::UInt32, f::UInt32, g::UInt32, h::UInt32)
    at = emit_header!(list, op, 8)
    list[at + 1] = a
    list[at + 2] = b
    list[at + 3] = c
    list[at + 4] = d
    list[at + 5] = e
    list[at + 6] = f
    list[at + 7] = g
    list[at + 8] = h
    return nothing
end
emit!(list::Commands, op::Operation, args...) = command!(list, op, args...)

# ## Buffers

# What a buffer or a texture is for. The numbers are those of WebGPU.
# The host copies a buffer with `READ_BACK` for itself: see `limits.jl`. A test reads others back, too.
const READ_BACK, INDEX, CORNERS, UNIFORM, STORAGE, INDIRECT = 0x0004, 0x0010, 0x0020, 0x0040, 0x0080, 0x0100
# Not in WebGPU: the buffer gets new values in many frames, as each `UNIFORM` does, and no shader writes into it. The host then makes two, so that the
# graphics card can still read one while the next values come: see "Two copies" in `host.jl`.
const TAKES_TURNS = 0x00010000
const COPIED, TEXTURE_BINDING, STORAGE_BINDING, ATTACHMENT = 0x0001, 0x0004, 0x0008, 0x0010
# Not in WebGPU either: each frame clears the texture before it draws on it. So figures of the same size can use one texture, because the graphics card draws their
# frames one after the other. The host of a webpage does that.
const ONE_FRAME = 0x00010000
# The texture is only for one `render!`, and what is on it is lost at the end, so the graphics card doesn't have to write it to memory.
#
# The texture still takes memory. An Apple chip draws a frame one small tile after the other, keeps the pixels of a tile inside the chip, and offers textures without memory
# for them. But it first collects the triangles of the whole `render!`, and has limited room for them. When a plot has more, such as a line of ten million points that
# crosses itself everywhere, the chip draws those that it has, and has to save its tiles in memory before it goes on. Without that memory, the frame fails: it is
# empty or magenta, or wgpu waits for it forever. How many triangles fit depends on the chip and the figure, and Metal doesn't tell.
const ONE_PASS = 0x00020000

"Make a buffer of `size` bytes on the graphics card."
buffer!(list, id, size, usage) = emit!(list, BUFFER, word(id), word(size), word(usage))

"Write a list of decimal numbers into a buffer, from the byte `offset` on, counted from 0."
@noinline function write!(list, buffer, offset, numbers)
    return command!(list, WRITE, (buffer, offset)) do
        word!(list, 4 * length(numbers))
        words!(list, numbers)
    end
end
function words!(list, numbers)
    for number in numbers
        word!(list, Float32(number))
    end
    return nothing
end
@noinline function words!(list::List{UInt32}, numbers::List{Float32})
    start = length(list) + 1
    set_length!(list, start - 1 + length(numbers))
    copy_bytes!(place_of(list, start), place_of(numbers, 1), 4 * length(numbers))
    return nothing
end

"Write a list of whole numbers into a buffer, from the byte `offset` on."
function write_whole!(list, buffer, offset, numbers)
    return command!(list, WRITE, (buffer, offset)) do
        word!(list, 4 * length(numbers))
        word!(list, numbers)
    end
end

"Write a list of words into a buffer."
@noinline function write_words!(list::List{UInt32}, buffer, words::List{UInt32})
    return command!(list, WRITE, (buffer, 0)) do
        word!(list, 4 * length(words))
        start = length(list) + 1
        set_length!(list, start - 1 + length(words))
        copy_bytes!(place_of(list, start), place_of(words, 1), 4 * length(words))
    end
end

"""
Fill a buffer with the `count` bytes of an array of the figure. The host has the arrays, by their numbers: a large array never
passes through the core.
"""
fill!(list, buffer, array, count) = emit!(list, FILL, word(buffer), word(array), word(count))

"Fill a buffer with zeros."
clear!(list, buffer) = emit!(list, CLEAR, word(buffer))

"Copy `size` bytes from the byte `offset` of one buffer to the start of another. The first one needs the usage `READ_BACK`."
copy!(list, from, offset, to, size) = emit!(list, COPY, word(from), word(offset), word(to), word(size))

drop_buffer!(list, id) = emit!(list, DROP_BUFFER, word(id))

# ## Textures

# How a texture saves a pixel. A shader for `SCREEN_FORMAT` fits the screen, whose format the host knows. `STENCIL8` is a counter from 0 to 255,
# and `DEPTH24_STENCIL8` a depth with such a counter.
@enum Format::UInt32 SCREEN_FORMAT = 0 RGBA8 DEPTH32 R32 R32U RG32U RGBA16 STENCIL8 DEPTH24_STENCIL8 R8

# The texture that the user sees: a window, a canvas of a web page, or a picture that is saved.
const SCREEN = 0
const NOTHING = typemax(UInt32)

"Make a texture that the graphics card draws on, for example the colors or the depths of a frame, with `samples` of them in each pixel."
function texture!(list, id, width, height, format::Format; samples = 1, usage = ATTACHMENT, levels = 1)
    return emit!(list, TEXTURE, word(id), word(width), word(height), 0x00000000, word(format), word(samples), word(usage), word(levels))
end
"Make a texture with a decimal number in each cell of a box. A shader can fill it, and read values that the graphics card mixes from the cells around a place."
volume_texture!(list, id, counts) = emit!(list, TEXTURE, word(id), word(counts[1]), word(counts[2]), word(counts[3]), word(R32), 0x00000001, word(TEXTURE_BINDING | STORAGE_BINDING), 0x00000001)
drop_texture!(list, id) = emit!(list, DROP_TEXTURE, word(id))

# ## Pipelines
#
# A *pipeline* is a shader compiled for the graphics card, with the settings to draw with it.

# What a shader reads or writes, in the order of the numbers after `@binding`, and the stage that uses it.
@enum Access::UInt32 READS_UNIFORM READS_BUFFER WRITES_BUFFER READS_TEXTURE READS_DEPTH READS_DEPTH_SAMPLES READS_VOLUME WRITES_VOLUME MIXES_VALUES READS_SAMPLES NO_ACCESS
const VERTEX, FRAGMENT, COMPUTING = 0x1, 0x2, 0x4
struct Binding
    access::Access
    stages::UInt8
end

# How a new color joins the one that is there: replace it, cover it by its opacity, add to it, or go under it,
# where only as much of the new color shows as the old one lets through. `EMPTY` leaves neither of them, and
# `LET_THROUGH` as much of the old one as the new color says. `LEAVE_ALONE` and `COVER_COLORS` cover the color as `COVER` does.
# The first one sets the alpha to 0, so that `smooth.wgsl` leaves the pixel as it is, and the second one keeps the alpha.
@enum Blend::UInt32 REPLACE COVER ADD UNDERLIE EMPTY LET_THROUGH LEAVE_ALONE COVER_COLORS
struct Target
    format::Format
    blend::Blend
end
@enum Topology::UInt32 TRIANGLES STRIP
# Which depths draw: every depth, only a nearer one, or one that is as near. With the format `STENCIL8`, each pixel has a counter in place of a
# depth: `COUNTS_DOWN` draws until it is at 0, one less each time, and `COUNTED` draws only where it is.
# `COUNTS_NEAR` counts down too, but only where it is as near as the depth. `FRONTS_DOWN` and `FRONTS_NEAR` are the same, but only triangles whose corners go
# counterclockwise count. The others are drawn until the counter is at 0 and leave it as it is.
@enum DepthTest::UInt32 ALWAYS NEARER AS_NEAR COUNTS_DOWN COUNTED COUNTS_NEAR FRONTS_DOWN FRONTS_NEAR
# A `format` of `SCREEN_FORMAT` means that there is no such texture.
struct Depth
    format::Format
    test::DepthTest
    writes::Bool
end
const NO_DEPTH = Depth(SCREEN_FORMAT, ALWAYS, false)

function bindings!(list, bindings)
    word!(list, length(bindings))
    for binding in bindings
        word!(list, (binding.access, binding.stages))
    end
    return nothing
end

"""
What a shader for several plots can draw: the plots of a `class` that have only the features and arrays in `with`, and lack only those in `without`. `class`
is 0 for a shader that only one kind of plot can use.
"""
struct Coverage
    class::UInt64
    with::UInt64
    without::UInt64
end
const ONE_PLOT = Coverage(0, 0, 0)
"Whether a shader with the coverage `one` can take the place of one with the coverage `other`."
covers(one::Coverage, other::Coverage) = one.class == other.class && other.with & ~one.with == 0 && other.without & ~one.without == 0
halves(word::UInt64) = (word % UInt32, (word >> 32) % UInt32)

"""
Make a pipeline that draws with the shader `code`, written in WGSL with the functions `vs` for the corners and
`fs` for the pixels. A host may take some time to compile it, and leaves out what is drawn with it until then. If the
host has another pipeline that covers what is `needed`, it takes that one and compiles nothing. The shader itself has a `coverage` that can be larger.
If the pipeline `has_runs`, each corner gets the number of `start_run!` at `@location(0)`.
"""
function pipeline!(list, id, code, bindings; targets, topology = STRIP, samples = 1, depth = NO_DEPTH, has_runs = false, coverage::Coverage = ONE_PLOT, needed::Coverage = coverage)
    return command!(list, RENDER_PIPELINE, (id, halves(coverage.class), halves(coverage.with), halves(coverage.without), halves(needed.with), halves(needed.without), topology, samples, depth.format, depth.test, depth.writes, has_runs)) do
        word!(list, length(targets))
        for target in targets
            word!(list, (target.format, target.blend))
        end
        bindings!(list, bindings)
        bytes!(list, text_bytes(code))
    end
end
text_bytes(code::String) = codeunits(code)
text_bytes(code) = code

"Make a pipeline that computes with the function `main` of the shader `code`."
function compute_pipeline!(list, id, code, bindings)
    return command!(list, COMPUTE_PIPELINE, (id,)) do
        bindings!(list, bindings)
        bytes!(list, text_bytes(code))
    end
end

# A level of a texture that a shader reads. Each level has half the width and height of the one before.
struct Level
    texture::UInt32
    level::UInt32
end
resource(buffer::Integer) = (0, buffer, 0)
resource(level::Level) = (1, level.texture, level.level)
# What tells a shader how to mix the values of a texture: those around a place, in proportion to their distance.
struct Mixer end
resource(::Mixer) = (2, 0, 0)

"Make a group: the buffers and textures for the bindings of `pipeline`, in their order."
function group!(list, id, pipeline, resources...)
    return command!(list, GROUP, id, pipeline, length(resources), map(resource, resources))
end
function group!(list, id, pipeline, buffers::Union{Vector{UInt32}, List{UInt32}}, others...)
    return command!(list, GROUP, (id, pipeline, length(buffers) + length(others))) do
        for buffer in buffers
            word!(list, resource(buffer))
        end
        word!(list, map(resource, others))
    end
end
drop_group!(list, id) = emit!(list, DROP_GROUP, word(id))

# ## Computing and drawing

"Start to compute. `dispatch!` follows."
compute!(list) = emit!(list, COMPUTE)

"Run a computation `x` times `y` times `z` times, each time for as many values as its shader says."
dispatch!(list, pipeline, group, x, y = 1, z = 1) = emit!(list, DISPATCH, word(pipeline), word(group), word(x), word(y), word(z))

"The same with `x`, `y` and `z` as the three whole numbers in the buffer `counts`, so that the graphics card decides how much it computes."
dispatch_indirect!(list, pipeline, group, counts) = emit!(list, DISPATCH_INDIRECT, word(pipeline), word(group), word(counts))

# A texture to draw on. The colors that it has stay, or the picture starts with the color `clear`.
struct Attachment
    texture::UInt32
    clears::Bool
    clear::NTuple{4, Float32}
end
Attachment(texture; clear = nothing) = attachment(texture, clear)
attachment(texture, ::Nothing) = Attachment(texture, false, (0.0f0, 0.0f0, 0.0f0, 0.0f0))
attachment(texture, clear) = Attachment(texture, true, clear)

"""
Start to draw on `attachments`, with the depths or counters in the texture `depth` if there is one. They start at
`far`, or stay if it is `nothing`. With depths and counters, the depths start at 1 and the counters at `far`, and both are lost at the end.
If the texture has several colors for each pixel and is `shown`, the screen gets their mean at the end, and the colors themselves are lost.
"""
function render!(list, attachments...; depth = NOTHING, far = nothing, shown = false)
    return command!(list, RENDER, (depth, far !== nothing, far === nothing ? 0.0f0 : Float32(far), shown, length(attachments))) do
        for a in attachments
            word!(list, (a.texture, a.clears, a.clear))
        end
    end
end

"""
Draw into the rectangle of the texture from (`x`, `y`), its left upper corner, in pixels. Nothing shows outside
of `scissor`, a rectangle of whole pixels: its left, top, width and height.
"""
viewport!(list, x, y, width, height, scissor) = emit!(list, VIEWPORT, word(Float32(x)), word(Float32(y)), word(Float32(width)), word(Float32(height)), word(scissor[1]), word(scissor[2]), word(scissor[3]), word(scissor[4]))

"""
Give all corners that are drawn next the whole number at the place `i` of `buffer`, counted from 0. WebGPU also has a number that a draw command adds to those of
the corners or the pieces, but DirectX doesn't show it to a shader if the graphics card wrote the command.
"""
start_run!(list, buffer, i) = emit!(list, START_RUN, word(buffer), word(4i))

"Draw `corners` corners, `pieces` times. The shader counts the pieces from `first` on."
draw!(list, pipeline, group, corners, pieces = 1, first = 0) = emit!(list, DRAW, word(pipeline), word(group), word(corners), word(pieces), word(first))

"Draw the corners whose numbers are in the buffer `indices`, `pieces` times."
draw_indexed!(list, pipeline, group, indices, corners, pieces = 1) = emit!(list, DRAW_INDEXED, word(pipeline), word(group), word(indices), word(corners), word(pieces))

"""
Draw as many corners and pieces as five whole numbers in the buffer `counts` say, from the byte `offset` on: the corners, the pieces, and
three zeros. A shader can write them, so that the graphics card decides how much it draws.
"""
draw_indirect!(list, pipeline, group, counts, offset) = emit!(list, DRAW_INDIRECT, word(pipeline), word(group), word(counts), word(offset))

"The same with the numbers of the corners in the buffer `indices`."
draw_indexed_indirect!(list, pipeline, group, indices, counts, offset) = emit!(list, DRAW_INDEXED_INDIRECT, word(pipeline), word(group), word(indices), word(counts), word(offset))

"End the frame, and show it."
finish!(list) = emit!(list, FINISH)

# ## Reading the commands

# Where a host is in a list of commands: the addresses of the next word, and of the end.
struct Words <: Record
    at::Address
    stop::Address
end
is_done(words::At{Words}) = words.at >= words.stop
function next!(words::At{Words}, ::Type{UInt32})
    is_done(words) && fault()
    word = load(UInt32, words.at)
    words.at += 4
    return word
end
next!(words::At{Words}, ::Type{Int}) = next!(words, UInt32) % Int
next!(words::At{Words}, ::Type{Bool}) = next!(words, UInt32) != 0
next!(words::At{Words}, ::Type{Float32}) = reinterpret(Float32, next!(words, UInt32))
next!(words::At{Words}, ::Type{T}) where {T <: Enum} = reinterpret(T, next!(words, UInt32))
# The bytes that `bytes!` or `write!` wrote: their address and their number.
function next_bytes!(words::At{Words})
    count = next!(words, Int)
    first = words.at
    words.at = after(first, 4 * cld(count, 4))
    return first, count
end

function Base.show(io::IO, ::MIME"text/plain", list::Commands)
    print(io, "Commands:")
    at = 1
    while at <= length(list)
        count = Int(list.words[at + 1])
        print(io, "\n  ", Operation(list.words[at]))
        foreach(word -> print(io, " ", word % Int32), list.words[at + 2:at + 1 + min(count, 12)])
        count > 12 && print(io, " … ", count, " words")
        at += 2 + count
    end
    return
end

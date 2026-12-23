# What the core tells the graphics card, as a list of commands. They have the shape of WebGPU, the graphics
# interface of browsers, so that a host only has to pass each one on. This list draws a triangle:
#
#     pipeline!(list, 1, shader; …)      make pipeline 1 from the text of a shader
#     buffer!(list, 1, 48, STORAGE)      make buffer 1, of 48 bytes
#     write!(list, 1, 0, corners)        fill it with the corners
#     group!(list, 1, 1, 1)              make group 1: the buffers that pipeline 1 reads
#     render!(list, SCREEN; …)           start to draw on the screen
#     draw!(list, 1, 1, 3)               draw 3 corners with pipeline 1 and group 1
#     finish!(list)                      end the picture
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
    DROP_BUFFER
    TEXTURE
    DROP_TEXTURE
    RENDER_PIPELINE
    COMPUTE_PIPELINE
    GROUP
    DROP_GROUP
    COMPUTE
    DISPATCH
    RENDER
    VIEWPORT
    DRAW
    DRAW_INDEXED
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
Base.setindex!(list::Commands, word::UInt32, i::Int) = list.words[i] = word

word!(list, word::UInt32) = (push!(list, word); nothing)
word!(list, value::Float32) = word!(list, reinterpret(UInt32, value))
word!(list, value::Union{Bool, Integer}) = word!(list, value % UInt32)
word!(list, value::Enum) = word!(list, reinterpret(UInt32, value))
word!(list, values::Tuple) = (foreach(value -> word!(list, value), values); nothing)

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

function bytes!(list::List{UInt32}, bytes::List{UInt8})
    count, start = length(bytes), length(list) + 1
    word!(list, count)
    set_length!(list, start + cld(count, 4))
    count == 0 || (list[length(list)] = 0)
    copy_bytes!(place_of(list, start + 1), place_of(bytes, 1), count)
    return nothing
end

# Write a command with `arguments`. `rest` writes the arguments of which there can be many.
@inline function command!(rest, list, operation::Operation, arguments::Tuple)
    word!(list, operation)
    at = length(list) + 1
    word!(list, 0)
    word!(list, arguments)
    rest()
    list[at] = (length(list) - at) % UInt32
    return nothing
end
@inline command!(list, operation::Operation, arguments...) = command!(() -> nothing, list, operation, arguments)

# ## Buffers

# What a buffer or a texture is for. The numbers are those of WebGPU.
const INDEX, UNIFORM, STORAGE, INDIRECT = 0x0010, 0x0040, 0x0080, 0x0100
const COPIED, TEXTURE_BINDING, ATTACHMENT = 0x0001, 0x0004, 0x0010

"Make a buffer of `size` bytes on the graphics card."
buffer!(list, id, size, usage) = command!(list, BUFFER, id, size, usage)

"Write a list of decimal numbers into a buffer, from the byte `offset` on, counted from 0."
function write!(list, buffer, offset, numbers)
    return command!(list, WRITE, (buffer, offset)) do
        word!(list, 4 * length(numbers))
        for number in numbers
            word!(list, Float32(number))
        end
    end
end

"""
Write `count` bytes of the array `source` into a buffer, from the byte `offset` on. The host has the array: a
large array never passes through the core. `first` is where the bytes begin in it, counted from 0.
"""
fill!(list, buffer, offset, source, first, count) = command!(list, FILL, buffer, offset, source, first, count)

drop_buffer!(list, id) = command!(list, DROP_BUFFER, id)

# ## Textures

# How a texture saves a pixel. A shader for `SCREEN_FORMAT` fits the screen, whose format the host knows.
@enum Format::UInt32 SCREEN_FORMAT = 0 RGBA8 DEPTH32 R32 R32U RG32U RGBA16 R8

# The texture that the user sees: a window, a canvas of a web page, or a picture that is saved.
const SCREEN = 0
const NOTHING = typemax(UInt32)

"Make a texture that the graphics card draws on, with `samples` colors in each pixel."
function texture!(list, id, width, height, format::Format; samples = 1, usage = ATTACHMENT, levels = 1)
    return command!(list, TEXTURE, id, width, height, format, samples, usage, levels)
end
drop_texture!(list, id) = command!(list, DROP_TEXTURE, id)

# ## Pipelines
#
# A *pipeline* is a shader compiled for the graphics card, with the settings to draw with it.

# What a shader reads or writes, in the order of the numbers after `@binding`, and the stage that uses it.
@enum Access::UInt32 READS_UNIFORM READS_BUFFER WRITES_BUFFER READS_TEXTURE READS_SAMPLES READS_DEPTH READS_DEPTH_SAMPLES
const VERTEX, FRAGMENT, COMPUTING = 0x1, 0x2, 0x4
struct Binding
    access::Access
    stages::UInt8
end

# How a new color joins the one that is there: replace it, cover it by its opacity, add to it, or let through
# as much of it as the new color says.
@enum Blend::UInt32 REPLACE COVER ADD LET_THROUGH
struct Target
    format::Format
    blend::Blend
end
@enum Topology::UInt32 TRIANGLES STRIP
# Which depths draw: every depth, only a nearer one, or one that is as near.
@enum DepthTest::UInt32 ALWAYS NEARER AS_NEAR
# A `format` of `SCREEN_FORMAT` means that there is no texture with depths.
struct Depth
    format::Format
    test::DepthTest
    writes::Bool
end
const NO_DEPTH = Depth(SCREEN_FORMAT, ALWAYS, false)

function bindings!(list, bindings)
    word!(list, length(bindings))
    for binding in bindings
        word!(list, binding.access)
        word!(list, binding.stages)
    end
    return nothing
end

"""
Make a pipeline that draws with the shader `code`, written in WGSL with the functions `vs` for the corners and
`fs` for the pixels. A host may take some time to compile it, and leaves out what is drawn with it until then.
"""
function pipeline!(list, id, code, bindings; targets, topology = STRIP, samples = 1, depth = NO_DEPTH)
    return command!(list, RENDER_PIPELINE, (id, topology, samples, depth.format, depth.test, depth.writes)) do
        word!(list, length(targets))
        for target in targets
            word!(list, target.format)
            word!(list, target.blend)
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
resource!(list, buffer::Integer) = word!(list, (0, buffer, 0))
resource!(list, level::Level) = word!(list, (1, level.texture, level.level))

"Make a group: the buffers and textures for the bindings of `pipeline`, in their order."
function group!(list, id, pipeline, resources...)
    return command!(list, GROUP, (id, pipeline, length(resources))) do
        foreach(resource -> resource!(list, resource), resources)
    end
end
function group!(list, id, pipeline, buffers::Union{Vector{UInt32}, List{UInt32}})
    return command!(list, GROUP, (id, pipeline, length(buffers))) do
        for buffer in buffers
            resource!(list, buffer)
        end
    end
end
drop_group!(list, id) = command!(list, DROP_GROUP, id)

# ## Computing and drawing

"Start to compute. `dispatch!` follows."
compute!(list) = command!(list, COMPUTE)

"Run a computation `x` times `y` times `z` times, each time for as many values as its shader says."
dispatch!(list, pipeline, group, x, y = 1, z = 1) = command!(list, DISPATCH, pipeline, group, x, y, z)

# A texture to draw on. The colors that it has stay, or the picture starts with the color `clear`. The picture is
# `resolved` into another texture by the mean of the samples of each pixel.
struct Attachment
    texture::UInt32
    resolved::UInt32
    clears::Bool
    clear::NTuple{4, Float32}
end
Attachment(texture; resolved = NOTHING, clear = nothing) = attachment(texture, resolved, clear)
attachment(texture, resolved, ::Nothing) = Attachment(texture, resolved, false, (0.0f0, 0.0f0, 0.0f0, 0.0f0))
attachment(texture, resolved, clear) = Attachment(texture, resolved, true, clear)

"""
Start to draw on `attachments`, with the depths in the texture `depth` if there is one. The depths start at
`far`, or stay if it is `nothing`.
"""
function render!(list, attachments...; depth = NOTHING, far = nothing)
    return command!(list, RENDER, (depth, far !== nothing, far === nothing ? 0.0f0 : Float32(far), length(attachments))) do
        for a in attachments
            word!(list, (a.texture, a.resolved, a.clears, a.clear))
        end
    end
end

"""
Draw into the rectangle of the texture from (`x`, `y`), its left upper corner, in pixels. Nothing shows outside
of `scissor`, a rectangle of whole pixels: its left, top, width and height.
"""
viewport!(list, x, y, width, height, scissor) = command!(list, VIEWPORT, Float32(x), Float32(y), Float32(width), Float32(height), scissor)

"Draw `corners` corners, `pieces` times."
draw!(list, pipeline, group, corners, pieces = 1) = command!(list, DRAW, pipeline, group, corners, pieces)

"Draw the corners whose numbers are in the buffer `indices`, `pieces` times."
draw_indexed!(list, pipeline, group, indices, corners, pieces = 1) = command!(list, DRAW_INDEXED, pipeline, group, indices, corners, pieces)

"End the picture, and show it."
finish!(list) = command!(list, FINISH)

# ## Reading the commands

# Where a host is in a list of commands.
mutable struct Words
    const words::Vector{UInt32}
    at::Int
end
Words(list::Commands) = Words(list.words, 1)
Base.isempty(words::Words) = words.at > length(words.words)
next!(words::Words, ::Type{UInt32}) = (word = words.words[words.at]; words.at += 1; word)
next!(words::Words, ::Type{Int}) = Int(next!(words, UInt32))
next!(words::Words, ::Type{Bool}) = next!(words, UInt32) != 0
next!(words::Words, ::Type{Float32}) = reinterpret(Float32, next!(words, UInt32))
next!(words::Words, ::Type{T}) where {T <: Enum} = T(next!(words, UInt32))
next!(words::Words, ::Type{NTuple{N, T}}) where {N, T} = ntuple(_ -> next!(words, T), Val(N))
next!(words::Words, ::Type{Binding}) = Binding(next!(words, Access), next!(words, UInt32))
next!(words::Words, ::Type{Target}) = Target(next!(words, Format), next!(words, Blend))
next!(words::Words, ::Type{Vector{T}}) where {T} = [next!(words, T) for _ in 1:next!(words, Int)]
# The bytes that `bytes!` or `write!` wrote.
function next!(words::Words, ::Type{Vector{UInt8}})
    count = next!(words, Int)
    first = 4 * (words.at - 1)
    words.at += cld(count, 4)
    return view(reinterpret(UInt8, words.words), (first + 1):(first + count))
end

function Base.show(io::IO, ::MIME"text/plain", list::Commands)
    print(io, "Commands:")
    words = Words(list)
    while !isempty(words)
        operation = next!(words, Operation)
        count = next!(words, Int)
        print(io, "\n  ", operation)
        foreach(_ -> print(io, " ", next!(words, UInt32) % Int32), 1:min(count, 12))
        count > 12 && print(io, " … ", count, " words")
        words.at += max(count - 12, 0)
    end
    return
end

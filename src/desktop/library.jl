# # The library of the viewer
#
# `src/host/library.jl` says what each function does. An address of the library is a `Ptr{Cvoid}` here. Julia gives a figure, a picture or
# a window back when nothing uses it any more.

# The library uses that of wgpu, which the system finds only if it is loaded already.
const LIBRARY = Base.OncePerProcess{Ptr{Cvoid}}() do
    Libdl.dlopen(wgpu_native_jll.libwgpu_native_path)
    return Libdl.dlopen(desktop_viewer_path())
end
const Address = Ptr{Cvoid}

# Call a function of the library: `@viewer viewer_wake(app::Address)::Cvoid`. A call can wait until the viewer's thread has drawn, so
# Julia's garbage collector may run meanwhile, on other threads of Julia.
macro viewer(call)
    f, result = call.args
    name = QuoteNode(f.args[1])
    return esc(:(@ccall gc_safe = true $(Expr(:$, :($(Libdl.dlsym)(LIBRARY(), $name))))($(f.args[2:end]...))::$result))
end

# ## The graphics card

"""
    Device()

The graphics card. Every figure draws with the same one: see [`device`](@ref).
"""
struct Device
    card::Address
end
const CORE_FAULT = "The viewer has read outside of a list or a message."
# The library calls this when the core finds a fault. The error leaves the call of the library.
leave_library()::Cvoid = error(CORE_FAULT)
function Device()
    device = Device(@viewer viewer_card(@cfunction(leave_library, Cvoid, ())::Ptr{Cvoid})::Address)
    check(device, true)
    return device
end
"The device that every figure of this Julia process draws with."
const device = Base.OncePerProcess{Device}(Device)

# Throw what the library says about a function that did not work.
function check(device::Device, works, figure::Address = C_NULL)
    text = Vector{UInt8}(undef, 2^16)
    count = @viewer viewer_faults(device.card::Address, figure::Address, text::Ptr{UInt8}, length(text)::UInt32)::UInt32
    count == 0 && return works || error(CORE_FAULT)
    error("The viewer failed: ", String(resize!(text, count)))
end

const INTERFACES = ("no interface", "no interface", "WebGPU", "Direct3D 11", "Direct3D 12", "Metal", "Vulkan", "OpenGL", "OpenGL ES")
"The name of the graphics card and of the system's interface to it, such as Metal."
function Base.show(io::IO, device::Device)
    text = Vector{UInt8}(undef, 256)
    count = @viewer viewer_describe_card(device.card::Address, text::Ptr{UInt8}, length(text)::UInt32)::UInt32
    print(io, "Device(", String(text[1:(count - 1)]), ", ", INTERFACES[text[count] - UInt8('0') + 1], ")")
    return
end

# ## Pictures

"""
    Picture(device, width, height; is_bgra = false)

A picture in the memory of the graphics card. [`pixels`](@ref) gives its colors. A figure that draws in a window needs a
picture with the order of colors of the window.
"""
mutable struct Picture
    const device::Device
    screen::Address
    const width::Int
    const height::Int
    const is_bgra::Bool
end
function Picture(device::Device, width, height; is_bgra = false)
    screen = @viewer viewer_picture(device.card::Address, width::UInt32, height::UInt32, is_bgra::UInt32)::Address
    screen == C_NULL && check(device, false)
    return finalizer(close, Picture(device, screen, width, height, is_bgra))
end
function Base.close(picture::Picture)
    picture.screen == C_NULL || @viewer viewer_close_picture(picture.device.card::Address, picture.screen::Address)::Cvoid
    picture.screen = C_NULL
    return
end

"The colors of a picture, 8 bits for each of red, green, blue and opacity, by column and row from the upper left corner."
function pixels(picture::Picture)
    colors = Matrix{NTuple{4, UInt8}}(undef, picture.width, picture.height)
    works = @viewer viewer_pixels(picture.device.card::Address, picture.screen::Address, colors::Ptr{Cvoid})::UInt32
    works == 1 || check(picture.device, false)
    picture.is_bgra && map!(((b, g, r, a),) -> (r, g, b, a), colors, colors)
    return colors
end

# ## Figures

"""
    Figure(device, screen)

What the library knows about a figure of Makie, and what the figure has on the graphics card. [`tell!`](@ref) says what changed, and
[`draw!`](@ref) draws the figure into a picture. It draws on `screen`, a [`Picture`](@ref) or a [`Window`](@ref), and on others with the
same order of colors.
"""
mutable struct Figure
    const device::Device
    figure::Address
    const is_bgra::Bool
end
Figure(device::Device, screen) =
    finalizer(close, Figure(device, @viewer(viewer_figure(device.card::Address, screen.screen::Address)::Address), screen.is_bgra))
function Base.close(figure::Figure)
    figure.figure == C_NULL || @viewer viewer_close_figure(figure.figure::Address)::Cvoid
    figure.figure = C_NULL
    return
end
"Give back the textures of the figure, which are as large as the window. The next frame makes them again."
rest!(figure::Figure) = @viewer viewer_rest(figure.figure::Address)::Cvoid
"Draw plots of `pieces` pieces or more without the hidden ones. This is for tests, which use small plots."
set_fewest_pieces!(figure::Figure, pieces) = @viewer viewer_fewest_pieces(figure.figure::Address, pieces::UInt32)::Cvoid
check(figure::Figure, works) = works == 1 ? nothing : check(figure.device, false, figure.figure)

# An array of the figure as the library takes it: see `GivenArray` in `src/host/host.jl`.
struct GivenArray
    number::UInt64
    count::Int
    place::Ptr{UInt8}
    copy::Ptr{Cvoid}
    owner::Ptr{Any}
end

# An array of a figure has these functions. `from` and `count` are whole values, counted in bytes.
"The number of bytes of an array."
count_bytes(bytes::Vector{UInt8}) = length(bytes)
"Copy `count` bytes of an array to `to`, from the byte `from` on, counted from 0."
copy_part!(to::Ptr{UInt8}, bytes::Vector{UInt8}, from, count) = (unsafe_copyto!(to, pointer(bytes, from + 1), count); nothing)
"Where Julia keeps the bytes of an array, or null if `copy_part!` has to compute them."
memory(array) = Ptr{UInt8}(C_NULL)

# `owner` is where Julia has the reference to the array.
give_part(to, owner, from, count)::Cvoid = copy_part!(to, unsafe_load(owner), from, count)

# Call `f` with the arrays as the library takes them.
function with_arrays(f, arrays)
    owners = collect(Any, values(arrays))
    ## The library holds its lock while it reads the arrays. A finalizer that closes a picture meanwhile would wait for that lock forever.
    GC.disable_finalizers()
    try
        GC.@preserve arrays owners begin
            given = [GivenArray(number, count_bytes(array), memory(array), @cfunction(give_part, Cvoid, (Ptr{UInt8}, Ptr{Any}, Int, Int)), pointer(owners, i))
                for (i, (number, array)) in enumerate(arrays)]
            return f(given)
        end
    finally
        GC.enable_finalizers()
    end
end
const NO_ARRAYS = Dict{UInt32, Vector{UInt8}}()

"""
    tell!(figure, message, arrays = Dict(); state = 1, first = 1, last = length(message))

Tell the library what `message[first:last]` says about the figure: see `describe!`. `arrays` has each array of the message by its number.
`state` is the number of one of several figures between which `draw_between!` moves.
"""
function tell!(figure::Figure, message::Vector{UInt8}, arrays = NO_ARRAYS; state = 1, first = 1, last = length(message))
    checkbounds(message, first:last)
    works = with_arrays(arrays) do given
        ## The library reads the arrays of Julia here, some of them through a function of Julia, so no garbage collection may start.
        GC.@preserve message @ccall $(Libdl.dlsym(LIBRARY(), :viewer_tell))(figure.figure::Address, state::UInt32, pointer(message, first)::Ptr{UInt8}, (last - first + 1)::UInt32,
            given::Ptr{GivenArray}, length(given)::UInt32)::UInt32
    end
    return check(figure, works)
end

"""
    run!(figure, screen, words, arrays = Dict())

Run `words`, commands that a core in this Julia session wrote. What they draw goes to `screen`.
"""
function run!(figure::Figure, screen, words::Vector{UInt32}, arrays = NO_ARRAYS)
    works = with_arrays(arrays) do given
        GC.@preserve screen @ccall $(Libdl.dlsym(LIBRARY(), :viewer_run))(figure.figure::Address, screen.screen::Address, words::Ptr{UInt32}, length(words)::UInt32,
            given::Ptr{GivenArray}, length(given)::UInt32)::UInt32
    end
    return check(figure, works)
end

"Draw the figure into a picture, with `px` pixels for a unit of the figure."
draw!(figure::Figure, picture::Picture, px) = draw_between!(figure, picture, 1, 1, 0, px)
"Draw a moment between two states of the figure into a picture: `first` at 0, and `second` at 1."
function draw_between!(figure::Figure, picture::Picture, first, second, moment, px)
    works = GC.@preserve picture @viewer viewer_draw_figure(figure.figure::Address, picture.screen::Address, first::UInt32, second::UInt32, moment::Float32, px::Float32)::UInt32
    return check(figure, works)
end

"Draw the figure into a picture as it is at the time `now`, in seconds from any start. Its transition and its animations go on to that time."
function draw_now!(figure::Figure, picture::Picture, now, px)
    works = GC.@preserve picture @viewer viewer_draw_at(figure.figure::Address, picture.screen::Address, now::Float64, px::Float32)::UInt32
    return check(figure, works)
end

"""
    piece_numbers(figure, width, height, px, area) -> Matrix

What lies at each pixel of the rectangle `area` of the figure, which is `width` x `height` pixels large: the number of the plot, or 0, and
the number of its piece, counted from 0. `area` has the left and top edge, the width and the height.
"""
function piece_numbers(figure::Figure, width, height, px, area)
    left, top, columns, rows = area
    numbers = Matrix{NTuple{2, UInt32}}(undef, columns, rows)
    works = @viewer viewer_numbers(figure.figure::Address, width::UInt32, height::UInt32, px::Float32, left::UInt32, top::UInt32, columns::UInt32, rows::UInt32, numbers::Ptr{Cvoid})::UInt32
    check(figure, works)
    return numbers
end

"""
    find_limits(figure, plot, left, right) -> (left, low, right, high), or nothing

The box around the part of a plot between two values of x, in the units of its positions. `plot` is the number of the plot.
The limits are infinite, and the lower ones above the higher ones, if nothing is there. For a plot that the last frame doesn't show there is no answer.
"""
function find_limits(figure::Figure, plot, left, right)
    words = Vector{UInt32}(undef, 7)
    works = @viewer viewer_find_limits(figure.figure::Address, plot::UInt32, left::Float32, right::Float32, words::Ptr{UInt32})::UInt32
    check(figure, works)
    words[7] == 1 || return nothing
    words[3] == 0 && return (Inf32, Inf32, -Inf32, -Inf32)
    return (-number_of(words[3]), -number_of(words[4]), number_of(words[5]), number_of(words[6]))
end
"""
    parts(arrays, messages...) -> UInt32

The parts of the viewer that a figure needs, each as a bit, after a core has read these messages of `describe!`, the first one with its arrays: see `find_parts!` in `src/viewer/parts.jl`.
"""
function parts(arrays, messages::Vector{UInt8}...)
    core = @viewer viewer_open(0x08000000::UInt32, false::UInt32, true::UInt32, typemax(UInt32)::UInt32)::Address
    for message in messages
        place = @viewer viewer_reserve_memory(core::Address, length(message)::UInt32)::Ptr{UInt8}
        copyto!(unsafe_wrap(Array, place, length(message)), message)
        @viewer viewer_read(core::Address, length(message)::UInt32, 1::UInt32)::Address
        for (number, array) in arrays
            width = Int(@viewer viewer_wants_points(core::Address, 1::UInt32, number::UInt32)::UInt32)
            width == 0 && continue
            for from in 0:(width * POINTS_AT_ONCE):(count_bytes(array) - 1)
                count = min(width * POINTS_AT_ONCE, count_bytes(array) - from)
                copy_part!(@viewer(viewer_reserve_memory(core::Address, count::UInt32)::Ptr{UInt8}), array, from, count)
                @viewer viewer_read_points(core::Address, 1::UInt32, number::UInt32, (from ÷ width)::UInt32, (count ÷ width)::UInt32)::Cvoid
            end
        end
    end
    found = @viewer viewer_parts(core::Address, 1::UInt32)::UInt32
    @viewer viewer_close(core::Address)::Cvoid
    return found
end
# The most points of a line that the core takes at once: see `large.jl`.
const POINTS_AT_ONCE = 2^16
# The decimal number with this place in the `order` of `limits.wgsl`.
number_of(order::UInt32) = reinterpret(Float32, order >> 31 == 1 ? order & 0x7fffffff : ~order)

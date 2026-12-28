# The library of the viewer: it writes commands as the core in Julia does, runs them with wgpu, and draws into pictures and windows.
#
# The shaders in the folder `desktop` are those of the experiment of 22 December, which draws an axis in a web page.
using Libdl, Test
using WgpuMakie
using WgpuMakie: Desktop, Description, describe!
include("core.jl")

const DEVICE = Desktop.device()
println(DEVICE)

shader(name) = read(joinpath(@__DIR__, "desktop", name * ".wgsl"), String)
bytes(values...) = collect(reinterpret(UInt8, Float32[number for value in values for number in value]))

# An array for `Desktop.run!` whose bytes Julia keeps in one place. Those of a plain vector count as computed.
struct InPlace
    bytes::Vector{UInt8}
end
Desktop.count_bytes(array::InPlace) = length(array.bytes)
Desktop.memory(array::InPlace) = pointer(array.bytes)

# The values that all pieces of a plot share, as `Uniforms` in the shaders has them, for a plot in the units of a picture
# of 200 x 100 points with 2 pixels each. `cap` is the shape of the ends of a line, and `segments` tells whether a line is
# made of separate segments.
function uniforms(; strokewidth = 0, cap = 0, segments = false)
    clip = (2 / 200, 0, 0, 0, 0, 2 / 100, 0, 0, 0, 0, 1, 0, -1, -1, 0, 1)
    same = (1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
    black = (0, 0, 0, 1)
    numbers(values...) = reinterpret(UInt8, UInt32[values...])
    return [bytes(clip, same, black, (0, 0, 400, 200), (1, 1, 1), 1, 2, strokewidth); numbers(cap, segments); bytes(0, 0, 0, 0)]
end

# A picture of 400 x 200 pixels: a rectangle, a line with a corner, a circle with a stroke, and a ring from curves, as a
# letter is.
function draw_all!(list, width = 400, height = 200)
    uniform, storage = ViewerCore.UNIFORM, ViewerCore.STORAGE
    reads(count) = (ViewerCore.Binding(ViewerCore.READS_UNIFORM, 0x3), ntuple(_ -> ViewerCore.Binding(ViewerCore.READS_BUFFER, 0x3), count)...)
    targets = (ViewerCore.Target(ViewerCore.SCREEN_FORMAT, ViewerCore.COVER),)
    next = Ref(0)
    function plot!(id, name, topology, shared, arrays...)
        ViewerCore.pipeline!(list, id, shader(name), reads(length(arrays)); targets, topology, samples = 4)
        buffers = map((shared, arrays...)) do values
            ViewerCore.buffer!(list, next[] += 1, length(values), values === shared ? uniform : storage)
            ViewerCore.write!(list, next[], 0, reinterpret(Float32, values))
            next[]
        end
        ViewerCore.group!(list, id, id, buffers...)
    end
    plot!(1, "triangles", ViewerCore.TRIANGLES, uniforms(), bytes((10, 10, 0, 1), (50, 10, 0, 1), (10, 50, 0, 1), (50, 10, 0, 1), (50, 50, 0, 1), (10, 50, 0, 1)), bytes((1, 0, 0, 1)))
    plot!(2, "lines", ViewerCore.STRIP, uniforms(), bytes((60, 10, 0, 1), (60, 50, 0, 1), (100, 50, 0, 1)), bytes((0, 0, 1, 1)), bytes(4))
    circle = bytes((30, 30), (-15, -15), (0, 0, 0), 0, (0, 0, 0, 1))
    plot!(3, "markers", ViewerCore.STRIP, uniforms(strokewidth = 2), bytes((130, 30, 0, 1)), bytes((0, 1, 0, 1)), circle)
    ## A diamond with bent sides and the hole in it, cut where they turn between up and down. The hole goes the other way.
    side(a, c, b) = (a, c, b)
    diamond(r) = (left = (0.5 - r, 0.5); right = (0.5 + r, 0.5); top = (0.5, 0.5 - r); bottom = (0.5, 0.5 + r); k = 0.5 - r; m = 0.5 + r;
        (side(left, (k, k), top), side(top, (m, k), right), side(right, (m, m), bottom), side(bottom, (k, m), left)))
    turned(sides) = map(((a, c, b),) -> (b, c, a), sides)
    pieces = bytes((number for sides in (diamond(0.5), turned(diamond(0.25))) for side in sides for number in side)...)
    plot!(4, "letters", ViewerCore.STRIP, uniforms(), bytes((175, 30, 0, 1)), bytes((0, 0, 0, 1)), circle, collect(reinterpret(UInt8, UInt32[0, 8])), pieces)
    ViewerCore.texture!(list, 1, width, height, ViewerCore.SCREEN_FORMAT; samples = 4)
    ViewerCore.render!(list, ViewerCore.Attachment(1; resolved = ViewerCore.SCREEN, clear = (1.0f0, 1.0f0, 1.0f0, 1.0f0)))
    ViewerCore.viewport!(list, 0, 0, width, height, (0, 0, width, height))
    ViewerCore.draw!(list, 1, 1, 6)
    ViewerCore.draw!(list, 2, 2, 4, 2)
    ViewerCore.draw!(list, 3, 3, 4)
    ViewerCore.draw!(list, 4, 4, 4)
    ViewerCore.finish!(list)
    return list
end

# The library of macOS that makes events, for the test of the touchpad.
const CORE_GRAPHICS = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"

@testset "Desktop host" begin
    @testset "Triangles, lines, markers and curves in a picture" begin
        picture = Desktop.Picture(DEVICE, 400, 200)
        figure = Desktop.Figure(DEVICE, picture)
        Desktop.run!(figure, picture, draw_all!(ViewerCore.Commands()).words)
        colors = Desktop.pixels(picture)
        ## The color at a place in points, with y up.
        at(x, y) = Int.(colors[2x + 1, 200 - 2y][1:3])
        @test at(30, 30) == (255, 0, 0)
        @test at(60, 30) == at(80, 50) == (0, 0, 255)
        @test at(65, 30) == (255, 255, 255)
        @test at(130, 30) == (0, 255, 0)
        @test at(114, 30) == (0, 0, 0)
        @test at(175, 30) == (255, 255, 255)
        @test at(164, 30) == (0, 0, 0)
        ## The share of a pixel that a curve covers makes soft edges.
        @test any(c -> c[1] == c[2] == c[3] && 50 < c[1] < 200, colors[320:380, 100:180])
        close(figure)
    end

    @testset "A computation fills a buffer that a shader draws from" begin
        picture = Desktop.Picture(DEVICE, 16, 16)
        figure = Desktop.Figure(DEVICE, picture)
        arrays = Dict(0x00000007 => bytes(-1, -1, 1, -1, -1, 1, 1, 1))
        list = ViewerCore.Commands()
        ViewerCore.buffer!(list, 1, 32, ViewerCore.STORAGE)
        ViewerCore.fill!(list, 1, 7, 32)
        ViewerCore.buffer!(list, 2, 32, ViewerCore.STORAGE)
        ViewerCore.compute_pipeline!(list, 1, """
            @group(0) @binding(0) var<storage, read> given: array<vec2f>;
            @group(0) @binding(1) var<storage, read_write> made: array<vec2f>;
            @compute @workgroup_size(4) fn main(@builtin(global_invocation_id) id: vec3u) { made[id.x] = min(given[id.x], vec2f(0, 1)); }
            """, (ViewerCore.Binding(ViewerCore.READS_BUFFER, ViewerCore.COMPUTING), ViewerCore.Binding(ViewerCore.WRITES_BUFFER, ViewerCore.COMPUTING)))
        ViewerCore.group!(list, 1, 1, 1, 2)
        ViewerCore.pipeline!(list, 2, """
            @group(0) @binding(0) var<storage, read> corners: array<vec2f>;
            @vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f { return vec4f(corners[i], 0, 1); }
            @fragment fn fs() -> @location(0) vec4f { return vec4f(0, 0, 1, 1); }
            """, (ViewerCore.Binding(ViewerCore.READS_BUFFER, ViewerCore.VERTEX),); targets = (ViewerCore.Target(ViewerCore.SCREEN_FORMAT, ViewerCore.REPLACE),))
        ViewerCore.group!(list, 2, 2, 2)
        ViewerCore.compute!(list)
        ViewerCore.dispatch!(list, 1, 1, 1)
        ViewerCore.render!(list, ViewerCore.Attachment(ViewerCore.SCREEN; clear = (1.0f0, 1.0f0, 1.0f0, 1.0f0)))
        ViewerCore.draw!(list, 2, 2, 4)
        ViewerCore.finish!(list)
        Desktop.run!(figure, picture, list.words, arrays)
        colors = Desktop.pixels(picture)
        @test all(==((0x00, 0x00, 0xff, 0xff)), colors[1:8, :])
        @test all(==((0xff, 0xff, 0xff, 0xff)), colors[9:16, :])
        close(figure)
    end

    @testset "An array reaches its buffer whole" begin
        ## Each pixel shows the four bytes of one number. The array is longer than the pieces that wgpu gets at a time.
        width, height = 700, 501
        picture = Desktop.Picture(DEVICE, width, height)
        figure = Desktop.Figure(DEVICE, picture)
        count = 4 * width * height - 3
        list = ViewerCore.Commands()
        ViewerCore.buffer!(list, 1, count, ViewerCore.STORAGE)
        ViewerCore.pipeline!(list, 1, """
            @group(0) @binding(0) var<storage, read> numbers: array<u32>;
            @vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f { return vec4f(vec2f(vec2u(i & 1, i >> 1)) * 2 - 1, 0, 1); }
            @fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f { return unpack4x8unorm(numbers[u32(at.y) * $(width) + u32(at.x)]); }
            """, (ViewerCore.Binding(ViewerCore.READS_BUFFER, ViewerCore.FRAGMENT),); targets = (ViewerCore.Target(ViewerCore.SCREEN_FORMAT, ViewerCore.REPLACE),))
        ViewerCore.group!(list, 1, 1, 1)
        Desktop.run!(figure, picture, list.words)
        list = ViewerCore.Commands()
        ViewerCore.fill!(list, 1, 3, count)
        ViewerCore.render!(list, ViewerCore.Attachment(ViewerCore.SCREEN; clear = (1.0f0, 1.0f0, 1.0f0, 1.0f0)))
        ViewerCore.draw!(list, 1, 1, 4)
        ViewerCore.finish!(list)
        for kind in (identity, InPlace)
            values = rand(UInt8, count)
            Desktop.run!(figure, picture, list.words, Dict(0x00000003 => kind(values)))
            @test reinterpret(UInt8, vec(Desktop.pixels(picture)))[1:count] == values
        end
        @test_throws ErrorException Desktop.run!(figure, picture, list.words, Dict(0x00000003 => zeros(UInt8, 4)))
        close(figure)
    end

    @testset "A window takes its first format of 8 bits that converts no colors" begin
        ## The numbers of the formats in `webgpu.h`.
        rgba, bgra, converted, wide = 0x00000016, 0x0000001b, 0x0000001c, 0x00000028
        plain(formats...) = @ccall $(Libdl.dlsym(Desktop.LIBRARY(), :viewer_plain_format))(UInt32[formats...]::Ptr{UInt32}, length(formats)::UInt32)::UInt32
        @test plain(converted, bgra, rgba, wide) == bgra
        @test plain(converted, wide) == 0
    end

    @testset "A fault in a shader is an error, and the host goes on" begin
        picture = Desktop.Picture(DEVICE, 400, 200)
        figure = Desktop.Figure(DEVICE, picture)
        faulty = ViewerCore.Commands()
        ViewerCore.pipeline!(faulty, 1, "nonsense", (); targets = ())
        @test_throws ErrorException Desktop.run!(figure, picture, faulty.words)
        Desktop.run!(figure, picture, draw_all!(ViewerCore.Commands()).words)
        @test Desktop.pixels(picture)[61, 141][1:3] == (0xff, 0x00, 0x00)
        close(figure)
    end

    @testset "A message that is no figure is an error, and the library goes on" begin
        picture = Desktop.Picture(DEVICE, 100, 100)
        figure = Desktop.Figure(DEVICE, picture)
        ## Messages of a real figure that end too early.
        message = copy(describe!(Description(), Figure(size = (100, 100))))
        for part in (4, 2, 1)
            @test_throws ErrorException Desktop.tell!(figure, message[1:(end - 1) ÷ part])
        end
        close(figure)
        @test length(Desktop.pixels(picture)) == 100 * 100
    end

    @static if Sys.isapple()
        @testset "macOS tells when the fingers touch the touchpad and leave it" begin
            ## A scroll event as the touchpad sends it. The numbers 88, 99 and 123 are fields of the event: whether it counts
            ## points, the phase of the fingers, and that of the movement after them.
            function scroll(points, fingers, movement)
                event = @ccall CORE_GRAPHICS.CGEventCreateScrollWheelEvent2(C_NULL::Ptr{Cvoid}, 0::UInt32, 1::UInt32, points::Int32, 0::Int32, 0::Int32)::Ptr{Cvoid}
                for (field, value) in ((88, 1), (99, fingers), (123, movement))
                    @ccall CORE_GRAPHICS.CGEventSetIntegerValueField(event::Ptr{Cvoid}, field::UInt32, value::Int64)::Cvoid
                end
                return Desktop.touch_event(Desktop.send(Ptr{Cvoid}, Desktop.class("NSEvent"), "eventWithCGEvent:", event))
            end
            @test scroll(5, 1, 0) == Desktop.Scrolled(0, 5, :started)
            @test scroll(5, 2, 0) == Desktop.Scrolled(0, 5, :moved)
            @test scroll(0, 4, 0) == Desktop.Scrolled(0, 0, :ended)
            @test scroll(5, 0, 1) == Desktop.Scrolled(0, 5, :started)
            @test scroll(5, 0, 2) == Desktop.Scrolled(0, 5, :moved)
            @test scroll(0, 0, 3) == Desktop.Scrolled(0, 0, :ended)
        end
    end

    if Sys.islinux()
        @testset "A touchpad on X11 scrolls by fractions of a step, and an emulated wheel doesn't add to it" begin
            touchpad, mouse = Cint(6), Cint(7)
            axes = [Desktop.ScrollAxis(2, false, 120), Desktop.ScrollAxis(3, true, 120)]
            scrolls = Desktop.X11Scrolls(C_NULL, 0, Dict(touchpad => axes, mouse => Desktop.ScrollAxis[]), Base.Event(true))
            mask, values = UInt8[0b1101], [5.0, 30.0, -60.0]
            event(kind, device, button = 0, flags = 0) = Desktop.XRawEvent(0, 0, 0, C_NULL, 0, kind, 0, device, 0, button, flags, 1, pointer(mask), pointer(values), C_NULL)
            GC.@preserve mask values begin
                @test Desktop.steps(scrolls, event(Desktop.RAW_MOTION, touchpad)) == (-0.25, 0.5)
                @test Desktop.steps(scrolls, event(Desktop.RAW_MOTION, mouse)) == (0, 0)
                @test Desktop.steps(scrolls, event(Desktop.RAW_BUTTON, touchpad, 4, Desktop.EMULATED)) == (0, 0)
                @test Desktop.steps(scrolls, event(Desktop.RAW_BUTTON, mouse, 5)) == (0, -1)
                @test Desktop.steps(scrolls, event(Desktop.RAW_BUTTON, mouse, 1)) == (0, 0)
            end
        end
    end

    @testset "A resting window on macOS wakes Julia only for input that can be for it" begin
        ## Functions in place of those of macOS, with the same arguments. They count the input of a user who works in two programs.
        global WOKEN, INPUTS, MODIFIERS, POINTER, GIVEN, RELEASED = 0, 1, 0, (900.0, 900.0), Ptr{Cvoid}(1), Ptr{Cvoid}[]
        send = @cfunction(_ -> (global WOKEN += 1; Cint(0)), Cint, (Ptr{Cvoid},))
        count = @cfunction((_, kind) -> UInt32(kind == 12 ? MODIFIERS : INPUTS), UInt32, (Int32, UInt32))
        event = @cfunction(_ -> GIVEN, Ptr{Cvoid}, (Ptr{Cvoid},))
        place = @cfunction(_ -> ComplexF64(POINTER...), ComplexF64, (Ptr{Cvoid},))
        release = @cfunction(event -> (push!(RELEASED, event); nothing), Cvoid, (Ptr{Cvoid},))
        watch = Ref(Desktop.InputWatch(send, C_NULL, (count, event, place, release), 1000))
        set!(name, value) = GC.@preserve watch unsafe_store!(Ptr{fieldtype(Desktop.InputWatch, name)}(Base.unsafe_convert(Ptr{Desktop.InputWatch}, watch) +
            fieldoffset(Desktop.InputWatch, Base.fieldindex(Desktop.InputWatch, name))), value)
        ## How often Julia is woken in the refreshes after an input.
        function wakes(refreshes = 20)
            global WOKEN = 0
            for _ in 1:refreshes
                @ccall $(Libdl.dlsym(Desktop.LIBRARY(), :viewer_on_refresh))(C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, C_NULL::Ptr{Cvoid}, 0::UInt64, C_NULL::Ptr{UInt64}, watch::Ptr{Desktop.InputWatch})::Cint
            end
            return WOKEN
        end
        use!(at = POINTER; modifiers = 0) = (global INPUTS += 1; global MODIFIERS += modifiers; global POINTER = at; wakes())
        set!(:right, 200.0)
        set!(:bottom, 100.0)
        @test wakes() == 20
        set!(:rests, 1)
        wakes()
        @test wakes() == 0
        @test use!() == 0
        @test use!((100.0, 50.0)) == 4
        ## The pointer leaves the window, and then moves on.
        @test use!((900.0, 50.0)) == 4
        @test use!((800.0, 50.0)) == 0
        @test use!(; modifiers = 1) == 4
        ## If macOS doesn't tell where the pointer is, it may be over the window.
        global GIVEN = C_NULL
        @test use!() == 4
        @test !isempty(RELEASED) && !(C_NULL in RELEASED)
        set!(:is_focused, 1)
        @test use!() == 4
        @test wakes(1000) == 1

        window = Desktop.Window("WgpuMakie test", 200, 100)
        @ccall $(Libdl.dlsym(Desktop.LIBRARY(), :viewer_place_of))(window.window::Ptr{Cvoid}, watch::Ptr{Desktop.InputWatch})::Cvoid
        points = Sys.isapple() ? 1 : window.scale
        @test all((watch[].right - watch[].left, watch[].bottom - watch[].top) .>= (200, 100) .* points)
        close(window)
    end

    @testset "A window follows its size" begin
        window = Desktop.Window("WgpuMakie test", 200, 100)
        figure = Desktop.Figure(DEVICE, window)
        fig = Figure(size = (200, 100))
        scatter!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 100), camera = campixel!), Point2f(50, 50))
        description = Description()
        Desktop.tell!(figure, copy(describe!(description, fig)), description.new_arrays)
        Desktop.show!(window, figure)
        ## The thread of the library draws it.
        @test timedwait(() -> (Desktop.take_input!(); window.is_drawn), 20; pollint = 0.02) === :ok
        before = size(window)
        resize!(window, 300, 150)
        ## The library draws the figure at the new size, although Julia lays it out for no other one.
        @test timedwait(20; pollint = 0.02) do
            Desktop.take_input!()
            return size(window) != before && window.is_drawn
        end === :ok
        @test any(event -> event == Desktop.Resized(size(window)...), Desktop.events!(window))
        @test isopen(window)
        Desktop.ask_to_close(window)
        @test !isopen(Desktop.look_up!(window))
        close(window)
        close(figure)
        @test !isopen(window)
    end

    @testset "A window lives on after its figure failed" begin
        window = Desktop.Window("WgpuMakie test", 200, 100)
        fig = Figure(size = (200, 100))
        scatter!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 100), camera = campixel!), Point2f(50, 50))
        description = Description()
        message = copy(describe!(description, fig))
        ## A scene that is its own parent. The core reads the message, and fails when the window has already begun a frame.
        damaged = copy(message)
        name = findfirst(codeunits("parent"), damaged)
        damaged[last(name) + 5] = 1
        shows(condition) = timedwait(() -> (Desktop.take_input!(); Desktop.look_up!(window); condition()), 20; pollint = 0.02) === :ok
        bad, good = Desktop.Figure(DEVICE, window), Desktop.Figure(DEVICE, window)
        Desktop.tell!(bad, damaged, description.new_arrays)
        Desktop.show!(window, bad)
        @test shows(() -> window.has_failed)
        before = size(window)
        resize!(window, 300, 150)
        @test shows(() -> size(window) != before)
        Desktop.tell!(good, message, description.new_arrays)
        Desktop.show!(window, good)
        @test shows(() -> window.is_drawn && !window.has_failed)
        foreach(close, (window, bad, good))
    end

    @testset "A program can close a window while it ends" begin
        ## Julia calls the functions of `atexit` from the last to the first, so this one runs after the viewer has ended its thread.
        program = """
            using WgpuMakie
            using WgpuMakie: Desktop
            atexit(() -> (Desktop.title!(window, "Last title"); close(window); print("closed")))
            window = Desktop.Window("WgpuMakie test", 200, 100)
            """
        output = Pipe()
        julia = run(pipeline(`$(Base.julia_cmd()) --project=$(Base.active_project()) -e $program`; stdout = output, stderr); wait = false)
        close(output.in)
        ends = timedwait(() -> process_exited(julia), 120) === :ok
        ends || kill(julia, Base.SIGKILL)
        @test ends && success(julia)
        @test read(output, String) == "closed"
    end
end

# ## The core in the library

symbol(name) = Libdl.dlsym(Desktop.LIBRARY(), name)
function read_message(core, message, state)
    room = ccall(symbol(:viewer_reserve_memory), Ptr{UInt8}, (Ptr{Cvoid}, UInt32), core, length(message))
    GC.@preserve message unsafe_copyto!(room, pointer(message), length(message))
    return ccall(symbol(:viewer_read), Ptr{UInt64}, (Ptr{Cvoid}, UInt32, UInt32), core, length(message), state)
end
# An answer of the library begins with the address of the commands and the number of their words.
function words(list::Ptr{UInt64})
    return copy(unsafe_wrap(Array, Ptr{UInt32}(unsafe_load(list, 1)), unsafe_load(list, 2)))
end
draw(core, moment, width, height) = words(ccall(symbol(:viewer_draw), Ptr{UInt64},
    (Ptr{Cvoid}, Float64, UInt32, UInt32, Float32, UInt32, UInt32), core, 0, 1, 2, moment, width, height))
draw_numbers(core, width, height, (x, y, columns, rows)) = words(ccall(symbol(:viewer_draw_numbers), Ptr{UInt64},
    (Ptr{Cvoid}, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32, UInt32), core, 1, width, height, x, y, columns, rows))

function busy_figure(title, color)
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1]; title)
    x = 0:0.1:10
    lines!(ax, x, sin.(x); linestyle = :dash, linewidth = 3, color)
    scatter!(ax, x, cos.(x); marker = :star5, markersize = 20, color = x, strokewidth = 1)
    heatmap!(Axis(fig[1, 2]), [i * j for i in 1:9, j in 1:9])
    mesh!(LScene(fig[2, 1]), Sphere(Point3f(0), 1); color = (:red, 0.5), transparency = true)
    volume!(LScene(fig[2, 2]), [Float32(i * j * k) for i in 1:9, j in 1:9, k in 1:9])
    return fig
end

@testset "The library writes the same commands as the core in Julia" begin
    viewer, core = ViewerCore.Viewer(), ccall(symbol(:viewer_open), Ptr{Cvoid}, (UInt32, UInt32, UInt32, UInt32), ViewerCore.EVERY_CARD_ALLOWS, false, true, ViewerCore.ALL_PARTS)
    for (state, fig) in enumerate((busy_figure("Before", :blue), busy_figure("After it", :red)))
        message = copy(describe!(Description(; transitions = true), fig))
        @test words(read_message(core, message, state)) == ViewerCore.read!(viewer, message, state).words
    end
    for moment in (0, 0, 0.3, 0.7, 1)
        @test draw(core, moment, 800, 600) == ViewerCore.draw_saved!(viewer, 0.0, 1, 2, Float32(moment), 800, 600).words
    end
    @test draw_numbers(core, 800, 600, (10, 20, 30, 40)) == ViewerCore.draw_numbers!(viewer, 800, 600, 2.0f0, (10, 20, 30, 40)).words
    ccall(symbol(:viewer_close), Cvoid, (Ptr{Cvoid},), core)
end

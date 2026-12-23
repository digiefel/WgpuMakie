# The viewer as a library that needs no Julia writes the same commands and draws the same pictures as in a Julia session:
#
#     julia --project=gen/core gen/core/build.jl library <folder>
#     julia --project=. test/library.jl <folder>
using WgpuMakie, Libdl, Test
using WgpuMakie: Description, describe!, ViewerCore, Desktop

const LIBRARY = dlopen(joinpath(abspath(ARGS[1]), "wgpu_makie_viewer.$(Libdl.dlext)"))
symbol(name) = dlsym(LIBRARY, name)

function read_message(core, message, state)
    room = ccall(symbol(:viewer_room), Ptr{UInt8}, (Ptr{Cvoid}, UInt32), core, length(message))
    GC.@preserve message unsafe_copyto!(room, pointer(message), length(message))
    return ccall(symbol(:viewer_read), Ptr{UInt64}, (Ptr{Cvoid}, UInt32, UInt32), core, length(message), state)
end
# The library returns where the address of the commands is, and after it the number of their words.
function words(list::Ptr{UInt64})
    return copy(unsafe_wrap(Array, Ptr{UInt32}(unsafe_load(list, 1)), unsafe_load(list, 2)))
end
draw(core, moment, width, height, px) = words(ccall(symbol(:viewer_draw), Ptr{UInt64},
    (Ptr{Cvoid}, UInt32, UInt32, Float32, UInt32, UInt32, Float32), core, 1, 2, moment, width, height, px))
draw_numbers(core, width, height, px, (x, y, columns, rows)) = words(ccall(symbol(:viewer_draw_numbers), Ptr{UInt64},
    (Ptr{Cvoid}, UInt32, UInt32, UInt32, Float32, UInt32, UInt32, UInt32, UInt32), core, 1, width, height, px, x, y, columns, rows))

function figure(title, color)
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
    viewer, core = ViewerCore.Viewer(), ccall(symbol(:viewer_open), Ptr{Cvoid}, ())
    for (state, fig) in enumerate((figure("Before", :blue), figure("After it", :red)))
        message = copy(describe!(Description(; transitions = true), fig))
        @test words(read_message(core, message, state)) == ViewerCore.read!(viewer, message, state).words
    end
    for moment in (0, 0, 0.3, 0.7, 1)
        @test draw(core, moment, 800, 600, 2) == ViewerCore.draw_between!(viewer, 1, 2, Float32(moment), 800, 600, 2.0f0).words
    end
    @test draw_numbers(core, 800, 600, 2, (10, 20, 30, 40)) == ViewerCore.draw_numbers!(viewer, 800, 600, 2.0f0, (10, 20, 30, 40)).words
    ccall(symbol(:viewer_close), Cvoid, (Ptr{Cvoid},), core)
end

# The library draws with its own connection to the graphics card.
const CARD = ccall(symbol(:viewer_card), Ptr{Cvoid}, ())
function faults()
    text = ccall(symbol(:viewer_faults), Ptr{UInt64}, (Ptr{Cvoid},), CARD)
    return String([unsafe_load(Ptr{UInt8}(unsafe_load(text, 1)), i) for i in 1:unsafe_load(text, 2)])
end
function run(host, screen, list, arrays = Desktop.GivenArray[])
    return ccall(symbol(:viewer_run), UInt32, (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{UInt64}, Ptr{Desktop.GivenArray}, UInt32), host, screen, list, arrays, length(arrays))
end

@testset "The library draws the same picture as a Julia session" begin
    @test isempty(faults())
    width, height, px = 800, 600, 2.0f0
    description = Description()
    message = copy(describe!(description, figure("A figure", :blue)))
    arrays = description.new_arrays

    core = ccall(symbol(:viewer_open), Ptr{Cvoid}, ())
    screen = ccall(symbol(:viewer_picture), Ptr{Cvoid}, (Ptr{Cvoid}, UInt32, UInt32), CARD, width, height)
    host = ccall(symbol(:viewer_host), Ptr{Cvoid}, (Ptr{Cvoid}, Ptr{Cvoid}), CARD, screen)
    owners = collect(Any, values(arrays))
    GC.@preserve arrays owners begin
        given = [Desktop.given_array(number, array, pointer(owners, i)) for (i, (number, array)) in enumerate(arrays)]
        @test run(host, screen, read_message(core, message, 1), given) == 1
    end
    list = ccall(symbol(:viewer_draw), Ptr{UInt64}, (Ptr{Cvoid}, UInt32, UInt32, Float32, UInt32, UInt32, Float32), core, 1, 1, 0, width, height, px)
    @test run(host, screen, list) == 1
    colors = Matrix{NTuple{4, UInt8}}(undef, width, height)
    @test ccall(symbol(:viewer_pixels), UInt32, (Ptr{Cvoid}, Ptr{Cvoid}, UInt32, UInt32, UInt32, UInt32, Ptr{Cvoid}), CARD, screen, 0, 0, width, height, colors) == 1

    viewer, session = ViewerCore.Viewer(), Desktop.Host(Desktop.device(), Desktop.Picture(Desktop.device(), width, height))
    Desktop.run!(session, ViewerCore.read!(viewer, message), arrays)
    Desktop.run!(session, ViewerCore.draw!(viewer, width, height, px))
    @test colors == Desktop.pixels(session.screen)
    @test length(unique(colors)) > 100

    ## A fault is no crash: the library says what is wrong, and goes on afterwards.
    faulty = ViewerCore.Commands()
    ViewerCore.pipeline!(faulty, 1, "nonsense", (); targets = ())
    words = faulty.words
    GC.@preserve words @test run(host, screen, UInt64[pointer(words), length(words)]) == 0
    @test occursin("nonsense", faults())
    ccall(symbol(:viewer_forget_faults), Cvoid, (Ptr{Cvoid},), CARD)
    @test isempty(faults())
    @test run(host, screen, list) == 1

    ccall(symbol(:viewer_close_host), Cvoid, (Ptr{Cvoid},), host)
    ccall(symbol(:viewer_close_screen), Cvoid, (Ptr{Cvoid},), screen)
    ccall(symbol(:viewer_close), Cvoid, (Ptr{Cvoid},), core)
end

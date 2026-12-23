# The core as a library, without Julia, writes the same commands as the core in a Julia session:
#
#     julia --project=gen/core gen/core/build.jl library <folder>
#     julia --project=. test/library.jl <folder>
using WgpuMakie, Libdl, Test
using WgpuMakie: Description, describe, describe!, ViewerCore

const LIBRARY = dlopen(joinpath(abspath(ARGS[1]), "viewer_core.$(Libdl.dlext)"))
symbol(name) = dlsym(LIBRARY, name)

function read_message(core, message, source, state)
    room = ccall(symbol(:viewer_room), Ptr{UInt8}, (Ptr{Cvoid}, UInt32), core, length(message))
    GC.@preserve message unsafe_copyto!(room, pointer(message), length(message))
    ccall(symbol(:viewer_read), Cvoid, (Ptr{Cvoid}, UInt32, UInt32, UInt32), core, length(message), source, state)
    return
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
        message = describe(fig)
        ViewerCore.read!(viewer, message, state, 1, length(message), state)
        read_message(core, message, state, state)
    end
    for moment in (0, 0, 0.3, 0.7, 1)
        @test draw(core, moment, 800, 600, 2) == ViewerCore.draw_between!(viewer, 1, 2, Float32(moment), 800, 600, 2.0f0).words
    end
    @test draw_numbers(core, 800, 600, 2, (10, 20, 30, 40)) == ViewerCore.draw_numbers!(viewer, 800, 600, 2.0f0, (10, 20, 30, 40)).words
    ccall(symbol(:viewer_close), Cvoid, (Ptr{Cvoid},), core)
end

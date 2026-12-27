using Test
using WgpuMakie
using Colors
using GeometryBasics
using Grafico

@test Makie.current_backend() === WgpuMakie

include("desktop.jl")
include("viewer.jl")
include("memory.jl")
include("camera.jl")
include("screen.jl")
include("animations.jl")
include("transitions.jl")
include("shaders.jl")
Sys.isapple() && include("mac_input.jl")
include("figures.jl")

using Test
using WgpuMakie
using Colors
using GeometryBasics
using Grafico

@test Makie.current_backend() === WgpuMakie

include("desktop.jl")
include("viewer.jl")

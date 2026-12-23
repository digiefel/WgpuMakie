# The core of the viewer as Julia code, which the package has only in its library: see `src/viewer/ViewerCore.jl`.
@isdefined(ViewerCore) || include(joinpath(@__DIR__, "..", "src", "viewer", "ViewerCore.jl"))

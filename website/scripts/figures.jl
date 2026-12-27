# Make the figures of parts of the website in one Julia, so that it loads the packages and compiles Makie once. `parts.jl` says what a part is:
#
#     julia --project=website/scripts website/scripts/figures.jl home wind-tunnel
#
# Each script gets a module of its own, because two scripts can use the same name for different things. It also begins with Makie's own theme.
using WgpuMakie
include("parts.jl")
const FIGURES = joinpath(WEBSITE, "figures")
const HOME = ("stars", "line", "measurements-to-heatmap", "heatmap-to-blob", "plots-2d", "plots-3d", "makie-logo")

function run_script(file)
    WgpuMakie.set_theme!()
    space = @eval module $(gensym(:script)) end
    seconds = @elapsed Base.include(space, file)
    println("$(relpath(file, WEBSITE)): $(round(Int, seconds)) s")
    return
end
for part in ARGS
    ## An array of another version of WgpuMakie can have the same file name, so nothing of the earlier figures may stay.
    earlier = part == "home" ? setdiff(readdir(mkpath(FIGURES)), demos(), [basename(BUILT)]) : [part]
    foreach(name -> rm(joinpath(FIGURES, name); recursive = true, force = true), earlier)
    part == "home" ? foreach(name -> run_script(joinpath(@__DIR__, "$name.jl")), HOME) : run_script(joinpath(WEBSITE, "demos", part, "figures.jl"))
    mark_built(part)
end

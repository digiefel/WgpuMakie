# Make all figures of the website in one Julia, so that it loads the packages and compiles Makie once:
#
#     julia --project=website/scripts website/scripts/all.jl
#
# Each script gets a module of its own, because two scripts can use the same name for different things. It also begins with Makie's own theme.
using WgpuMakie
for script in ("stars", "line", "measurements-to-heatmap", "heatmap-to-blob", "plots-2d", "plots-3d", "makie-logo", "demos", "presentation/make")
    WgpuMakie.set_theme!()
    space = @eval module $(gensym(script)) end
    seconds = @elapsed Base.include(space, joinpath(@__DIR__, "$script.jl"))
    println("$script: $(round(Int, seconds)) s")
end

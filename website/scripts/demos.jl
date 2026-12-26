# The figures of the demos, from the programs that their pages show.
# julia --project=website/scripts website/scripts/demos.jl
include("page.jl")
const EXAMPLES = joinpath(dirname(dirname(@__DIR__)), "examples")
# `MARKERS=20000` makes figures with fewer points, for tests on a computer without a graphics card.
few(count) = min(count, parse(Int, get(ENV, "MARKERS", "$count")))

# ## Wind tunnel
set_theme!()
include_string(@__MODULE__, readuntil(joinpath(EXAMPLES, "11_fluid.jl"), "\nfigure, "), "11_fluid.jl")
for (name, count) in ("100-thousand" => 100_000, "1-million" => 1_000_000, "4-million" => 4_000_000)
    figure, _ = wind_tunnel(few(count); size = (800, 400))
    save_page("wind-tunnel/$name-points", figure)
end

# ## Animated particles
set_theme!(PAGE)
module Blob
include(joinpath(dirname(@__DIR__), "living-blob.jl"))
end
for (name, most) in (("desktop", 1_000_000), ("phone", 300_000))
    figure, axis, plot, _ = Blob.living_blob(few(most); count = 0.4 * few(most))
    ## Here the scene of the blob reaches beyond the figure, for a window of another shape.
    scene = only(filter(block -> block isa LScene, figure.content)).scene
    beyond, camera = 600, cameracontrols(scene)
    camera.fov[] = 2atand(tand(camera.fov[] / 2) * (700 + 2beyond) / 700)
    scene.viewport[] = Rect2i(-beyond, -beyond, 900 + 2beyond, 700 + 2beyond)
    update_cam!(scene, camera)
    save_page("animated-particles/blob-$name", figure, axis => fades())
end

# ## Surface and meshes
set_theme!()
save_page("surface-and-meshes/figure", run_program("surface-and-meshes.jl")(:fig))

# ## Composite figures: the figure after each part of the program
set_theme!()
let program = first(split(read(joinpath(dirname(@__DIR__), "four-panels.jl"), String), r"^display"m)), (start, parts...) = split(program, r"^(?=# ## )"m)
    for k in 1:length(parts)
        space = Module()
        set_theme!()
        Base.include_string(space, start * join(parts[1:k]), "four-panels.jl")
        save_page("composite-figures/step-$k", Base.invokelatest(getglobal, space, :fig))
    end
end

# The presentation that index.html plays: one figure for each step, and a list of the slides. It also makes the pictures
# of "How this works".
#
#     julia --project=website/scripts website/demos/how-a-plot-gets-drawn/figures.jl
include(joinpath(@__DIR__, "film.jl"))
for part in filter(startswith("slides-"), readdir(@__DIR__))
    include(joinpath(@__DIR__, part))
end
write_slides()
include(joinpath(@__DIR__, "how-this-works.jl"))

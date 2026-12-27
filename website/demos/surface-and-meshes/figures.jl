# The figure of the surface and the meshes, from the program that its page shows, and the smaller one of the card in the gallery.
include("../../scripts/page.jl")
set_theme!()
let figure = run_program(joinpath(@__DIR__, "surface-and-meshes.jl"))(:fig)
    save_page("surface-and-meshes/figure", figure)
    resize!(figure, 960, 600)
    save_page("surface-and-meshes/card", figure)
end

# What the scripts share that make the figures of the website. Each script saves its figures in `figures`, one page for each figure:
#
#     julia --project=scripts scripts/stars.jl
#
# `play!` gives a figure the way from the one before it, and the page draws the moments between the two.
using WgpuMakie, WebGPU, LinearAlgebra
using WgpuMakie.Makie, WgpuMakie.Makie.Colors
using WgpuMakie.Makie.GeometryBasics: Mat4d, Vec3d, Point3d
using WgpuMakie: Shader, Shaders, Transition, Animation, play!
WgpuMakie.activate!()

const GROUND, INK, DIM, GRID = colorant"#0b0b0e", colorant"#ededf0", colorant"#8f8f9a", colorant"#1f1f26"
const PAGE = Theme(backgroundcolor = GROUND, textcolor = INK, Axis = (; backgroundcolor = :transparent, xgridcolor = GRID, ygridcolor = GRID,
    topspinevisible = false, rightspinevisible = false, leftspinecolor = DIM, bottomspinecolor = DIM, xtickcolor = DIM, ytickcolor = DIM, xticklabelcolor = DIM, yticklabelcolor = DIM))
set_theme!(PAGE)

const WEBSITE = dirname(@__DIR__)
const PKG = abspath(get(ENV, "WGPUMakie_DIR", joinpath(dirname(WEBSITE), "wgpumakie")))
const FIGURES, EXAMPLES = joinpath(WEBSITE, "figures"), joinpath(PKG, "examples")
# `MARKERS=20000` makes demos with fewer points, for tests on a computer without a graphics card.
few(count) = min(count, parse(Int, get(ENV, "MARKERS", "$count")))
"""
Save a figure for the page, with the shaders for the way to it or with animations: `save_page("stars/map-phone", figure)`. All figures of a folder share
their arrays, and `figures/viewer.js` draws the figures of all folders.
"""
function save_page(name, figure, ways::Pair...)
    play_shaders!(figure, ways...)
    file = joinpath(FIGURES, "$name.html")
    mkpath(dirname(file))
    save(file, figure; folder = "arrays")
    WgpuMakie.join_viewer(joinpath(dirname(file), "arrays", "viewer.js"), joinpath(FIGURES, "viewer.js"))
    println(name)
    return
end
play_shaders!(figure) = nothing
play_shaders!(figure, ways::Pair...) = play!(() -> nothing, figure, Shader(ways...))
play_shaders!(figure, ways::Pair{<:Any, Animation}...) = play!(figure, Shader(ways...))

# Numbers with few digits, which make a file smaller.
short(p::T, digits = 2048) where {T} = T((round.(p .* digits) ./ digits)...)
smooth(t) = t * t * (3 - 2t)
mix(a, b, t) = a + (b - a) * t
box(left, bottom, width, height) = BBox(left, left + width, bottom, bottom + height)

# An animation that only fades: the page sets `seen`, from 0 to 1.
dim(now, i) = Vec4f(now.color[1], now.color[2], now.color[3], now.color[4] * now.seen)
fades() = Animation(; pixels = dim, parameters = (; seen = 1.0))

# Run a program that the website shows, up to the line that opens a window. Returns a function that gives its values by their names.
function run_program(file)
    space = Module()
    Base.include_string(space, first(split(read(file, String), r"^display"m)), basename(file))
    return name -> Base.invokelatest(getglobal, space, name)
end

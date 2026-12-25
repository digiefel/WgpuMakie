# The logo of Makie above the footer: a scatter plot whose points lie far apart like stars, and come together to the logo.
# julia --project=website/scripts website/scripts/makie-logo.jl
#
# `makie-logo.png` is a picture of images/logo_with_text_dark.svg from https://github.com/MakieOrg/Makie.jl, 960 pixels wide and without a ground.
include("page.jl")
using Random

const LOGO = Makie.FileIO.load(joinpath(@__DIR__, "makie-logo.png"))
const ACROSS, APART = 480, 2.0   # how wide the logo is and how far its points are from each other, in units of the page

# The points of the logo in rows and columns, each with the color that the picture has there.
places, colors = Point2f[], RGBf[]
let (tall, wide) = size(LOGO), scale = wide / ACROSS
    for y in APART/2:APART:tall/scale, x in APART/2:APART:ACROSS
        pixel = LOGO[clamp(round(Int, y * scale), 1, tall), clamp(round(Int, x * scale), 1, wide)]
        Makie.Colors.alpha(pixel) > 0.5 || continue
        push!(places, Point2f(x - ACROSS / 2, round(tall / scale / 2) - y))
        push!(colors, RGBf(red(pixel), green(pixel), blue(pixel)))
    end
end
Random.seed!(1)
stars = [Point2f(round(500randn()), round(110randn())) for _ in places]

# Each point begins at its own moment and goes in a bow.
function gather(before, after, moment, i)
    start = 0.4f0 * mod(i * 0.618034f0, 1.0f0)
    share = clamp((moment - start) / 0.6f0, 0.0f0, 1.0f0)
    share = share * share * (3 - 2share)
    way = after.positions[i] - before.positions[i]
    bow = 0.3f0 * share * (1 - share)
    return (; positions = before.positions[i] + share * way + bow * Vec3f(-way[2], way[1], 0))
end

# The figure is as large as the logo. Its scene reaches beyond it, because the canvas of the page is as wide as the window. The page moves the camera so that
# each point lies on whole pixels.
const BEYOND = 1500
function logo_figure(positions)
    figure = Figure(; size = (480, 196), figure_padding = 0)
    data = LScene(figure; bbox = box(-BEYOND, -BEYOND, 480 + 2BEYOND, 196 + 2BEYOND), show_axis = false, scenekw = (; camera = cam2d!, clear = false))
    scatter!(data, positions; color = colors, markersize = 1.9, marker = Circle)
    return figure
end
save_page("makie/stars", logo_figure(stars))
save_page("makie/logo", logo_figure(places), Scatter => Transition(elements = gather))

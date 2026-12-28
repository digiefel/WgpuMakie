# What the presentation is made of. Each step is a Makie figure of 1280 x 720 units, and the viewer of WgpuMakie draws the moments between two steps:
# parts with the same name move, texts are written, and all else fades. This file has the helpers, `slides-*.jl` the figures.
using WgpuMakie, WebGPU, WgpuMakie.Makie, WgpuMakie.Makie.Colors
import WgpuMakie.Makie.GeometryBasics as GB
using WgpuMakie.Makie.GeometryBasics: Mat4d, Vec4d
using LinearAlgebra, Random, JSON, MsgPack
WgpuMakie.activate!()

const W, H = 1280, 720
const GROUND, INK, DIM, LINE, CODE = "#0b0b0e", "#ededf0", "#8f8f9a", "#2a2a33", "#17171c"
const BLUE, ORANGE, GREEN, PINK, YELLOW, PURPLE = "#8ea4ff", "#ff9d5c", "#7bd8a0", "#f27fb2", "#ffd166", "#c79bff"
const SANS, BOLD, MONO = "TeX Gyre Heros Makie", "TeX Gyre Heros Makie Bold", joinpath(@__DIR__, "JuliaMono.ttf")

const THEME = Theme(
    fonts = (; regular = SANS, bold = BOLD), backgroundcolor = GROUND, textcolor = INK, fontsize = 16,
    Axis = (; backgroundcolor = :transparent, xgridcolor = LINE, ygridcolor = LINE, topspinevisible = false, rightspinevisible = false, leftspinecolor = DIM, bottomspinecolor = DIM,
        xtickcolor = DIM, ytickcolor = DIM, xticklabelcolor = DIM, yticklabelcolor = DIM, titlefont = SANS),
)

# ## Names

# The name of each part, and how it comes and goes: `:fade` or `:write`, by the transitions in `WgpuMakie.Shaders`.
const NAMES, CHANGES = IdDict{Any, String}(), IdDict{Any, Symbol}()
# Sentences and lines of code, with the function that draws each: they come before the movement that they explain.
const LEADS = IdDict{Any, Any}()
WgpuMakie.part_name(part::Makie.AbstractPlot) = get(NAMES, part, nothing)
WgpuMakie.part_name(part::Makie.Block) = get(NAMES, part, nothing)
function named!(part, name, change = nothing)
    NAMES[part] = string(name)
    isnothing(change) || (CHANGES[part] = change)
    return part
end

# ## Drawing on a figure. All places are in units of the figure, from the lower left corner.

rgba(color, alpha = 1) = (c = Makie.to_color(color); RGBAf(red(c), green(c), blue(c), Colors.alpha(c) * alpha))
raise!(plot, z) = (z == 0 || translate!(plot, 0, 0, z); plot)

"Write a text, or several at once. The same text at another place in the next step moves there."
function txt!(f, text, at; size = 22, color = INK, alpha = 1, align = (:left, :center), font = SANS, name = text isa AbstractString ? "text $text" : "text $(hash(text))", change = :fade, z = 0, rotation = 0)
    many = text isa AbstractVector
    plot = text!(f.scene, many ? Point2f.(at) : Point2f(at); text, fontsize = size, color = color isa AbstractVector ? rgba.(color, alpha) : rgba(color, alpha), align, font, rotation)
    return raise!(named!(plot, name, change), z)
end
function code!(f, text, at; size = 22, change = :write, leads = change === :write, options...)
    plot = txt!(f, text, at; font = MONO, size, change, options...)
    leads && (LEADS[plot] = f -> code!(f, text, at; size, change, options...))
    return plot
end
"The sentence under the picture."
function say!(f, text)
    plot = txt!(f, text, (W / 2, 50); size = 25, align = (:center, :center), name = "sentence $text")
    LEADS[plot] = f -> say!(f, text)
    return plot
end

line!(f, points, name; color = INK, alpha = 1, width = 2, change = :fade, z = 0, linestyle = nothing) =
    raise!(named!(lines!(f.scene, Point2f.(points); color = color isa AbstractVector ? rgba.(color, alpha) : rgba(color, alpha), linewidth = width, linestyle, joinstyle = :round), name, change), z)
segments!(f, points, name; color = INK, alpha = 1, width = 2, change = :fade, z = 0) =
    raise!(named!(linesegments!(f.scene, Point2f.(points); color = color isa AbstractVector ? rgba.(color, alpha) : rgba(color, alpha), linewidth = width), name, change), z)
dots!(f, points, name; color = YELLOW, alpha = 1, size = 10, marker = Circle, change = :fade, z = 0, options...) =
    raise!(named!(scatter!(f.scene, Point2f.(points); color = color isa AbstractVector ? rgba.(color, alpha) : rgba(color, alpha), markersize = size, marker, options...), name, change), z)

# The outline of a rectangle with round corners, always with as many points.
function rounded(x, y, w, h, r)
    corner(cx, cy, from) = [Point2f(cx + r * cos(a), cy + r * sin(a)) for a in range(from, from + pi / 2; length = 8)]
    return [corner(x + w - r, y + h - r, 0); corner(x + r, y + h - r, pi / 2); corner(x + r, y + r, pi); corner(x + w - r, y + r, 3pi / 2)]
end
function area!(f, points, name; color = CODE, alpha = 1, z = 0, change = :fade)
    ps = Point2f.(points)
    middle = sum(ps) / length(ps)
    faces = [GB.GLTriangleFace(1, i + 1, mod1(i, length(ps)) + 1 > length(ps) ? 2 : i + 2) for i in 1:length(ps)]
    plot = mesh!(f.scene, [[middle]; ps], faces; color = rgba(color, alpha), shading = false)
    return raise!(named!(plot, name, change), z)
end
"A box from its lower left corner, with a border."
function box!(f, (x, y), (w, h), name; fill = CODE, border = LINE, alpha = 1, width = 1.5, r = 12, z = 0, change = :fade)
    outline = rounded(x, y, w, h, min(r, w / 2, h / 2))
    isnothing(fill) || area!(f, outline, "$name fill"; color = fill, alpha, z, change)
    isnothing(border) || line!(f, [outline; [outline[1]]; [outline[2]]], "$name border"; color = border, alpha, width, z, change)
    return
end
function arrow!(f, from, to, name; color = DIM, alpha = 1, width = 2, size = 11, z = 0, change = :fade, via = ())
    a, b = Point2f(from), Point2f(to)
    before = isempty(via) ? a : Point2f(last(via))
    way = (b - before) / norm(b - before)
    line!(f, Point2f[a, via..., b - 0.6size * way], "$name line"; color, alpha, width, z, change)
    dots!(f, [b - 0.5size * way], "$name tip"; color, alpha, size, marker = :rtriangle, rotation = atan(way[2], way[1]), z, change)
    return
end

"An axis of Makie at a place of the figure."
axis!(f, (x, y), (w, h), name; options...) = named!(Axis(f; bbox = BBox(x, x + w, y, y + h), options...), name)

using WgpuMakie: Description, describe!, Shader, Shaders, Transition
"Give the plots of a figure their transitions."
function set_changes!(f)
    found = [p => way(CHANGES[p]) for p in values(parts(f)) if haskey(CHANGES, p)]
    isempty(found) || WgpuMakie.set_transitions!(f, Shader(found...))
    return f
end
way(change::Symbol) = (; fade = Shaders.Fade, write = Shaders.Write)[change]
# The bytes of an array that the viewer gets.
bytes_of(many) = WgpuMakie.array_bytes(many)

# ## Steps

# A step is a figure. A beat goes through a list of steps in `seconds`, and then the picture stands still for `hold` seconds.
struct Beat
    steps::Vector{Int}
    seconds::Float64
    hold::Float64
    ease::String
end
mutable struct Slide
    const title::String
    const beats::Vector{Beat}
    picture::Int   # the step that the list below the presentation shows
end
# The folder of the presentation, how many steps it has so far, and its slides.
const FOLDER, COUNT, SLIDES = joinpath(dirname(dirname(@__DIR__)), "figures", "how-a-plot-gets-drawn"), Ref(0), Slide[]
slide!(title) = (push!(SLIDES, Slide(title, Beat[], 0)); nothing)
"Show the newest step in the list of the slides. Without this, the list shows the last step of the slide."
picture!() = (SLIDES[end].picture = COUNT[]; nothing)
beat!(steps, seconds, hold, ease = "smooth") = push!(SLIDES[end].beats, Beat(steps, seconds, hold, ease))
function figure_of(draw)
    return with_theme(THEME) do
        f = Figure(; size = (W, H), figure_padding = 0)
        draw(f)
        f
    end
end

# A movement from one step to the next has four parts, so that nothing new is drawn over something that leaves, and a sentence or a line of code comes
# before what it explains:
#
#     step before ─────▶ without what leaves ─────▶ with the new sentence ─────▶ without what else is new ─────▶ step
#                 LEAVE                      SAY                         seconds                          ENTER
#
# The figures in the middle are the steps themselves, drawn again without the parts that the other one lacks.
const LEAVE, SAY, ENTER = 0.35, 0.6, 0.5
const LAST, LAST_FIGURE = Ref{Any}(identity), Ref{Any}(nothing)   # the function that drew the last step, and its figure

"The parts of a figure with a name of ours. A text also counts as another part when it says something else."
function parts(f)
    found = Dict{String, Any}()
    add!(scene, at) = foreach(p -> haskey(NAMES, p) && (found["$at/$(NAMES[p])$(said(p))"] = p), scene.plots)
    add!(f.scene, "")
    for block in f.content
        found[NAMES[block]] = block
        add!(block.scene, NAMES[block])
    end
    return found
end
said(p) = p isa Makie.Text ? " says $(p.text[])" : ""
"The new sentences and lines of code of the figure `after`."
leads(before, after) = (old = parts(before); [LEADS[p] for (name, p) in parts(after) if haskey(LEADS, p) && !haskey(old, name)])
"The figure of `draw` without the parts that `other` lacks."
function without(draw, other)
    f, there = figure_of(draw), parts(other)
    lacking = [name => part for (name, part) in parts(f) if !haskey(there, name)]
    blocks = [name for (name, part) in lacking if part isa Makie.Block]
    for (name, part) in lacking
        part isa Makie.Block ? delete!(part) : any(b -> startswith(name, "$b/"), blocks) || delete!(name[1] == '/' ? f.scene : there_scene(f, name), part)
    end
    return f
end
there_scene(f, name) = only(b for b in f.content if startswith(name, NAMES[b] * "/")).scene
"What the viewer gets for a figure, to see whether two are the same."
drawn(f) = (set_changes!(f); d = Description(; transitions = true); m = copy(collect(describe!(d, f))); (m, [k => bytes_of(v) for (k, v) in sort!(collect(d.new_arrays); by = first)]))

"Save a figure as the next step."
function add!(f)
    COUNT[] += 1
    save(joinpath(mkpath(FOLDER), "step-$(COUNT[]).html"), f; folder = "arrays")
    return COUNT[]
end
"""
Add a step. With `split = false` everything happens at once, for changes such as pixels that appear over a marker.
"""
function step!(draw; seconds = 1.2, hold = 2, ease = "smooth", split = true)
    f = figure_of(draw)
    if split && !isnothing(LAST_FIGURE[])
        before = LAST_FIGURE[]
        way, times = [before, without(LAST[], f), without(draw, before), f], [LEAVE, seconds, ENTER]
        look = drawn.(way)
        said_first = leads(before, f)
        if look[2] != look[3] && !isempty(said_first)
            with_leads = without(LAST[], f)
            foreach(add! -> add!(with_leads), said_first)
            way, times = [before, way[2], with_leads, without(draw, with_leads), f], [LEAVE, SAY, seconds, ENTER]
            look = drawn.(way)
        end
        moves = [k for k in eachindex(times) if look[k] != look[k + 1]]
        for k in moves
            beat!([add!(set_changes!(way[k + 1]))], times[k], k == moves[end] ? hold : 0.0, ease)
        end
        isempty(moves) && beat!([add!(set_changes!(f))], 0.01, hold)
    else
        beat!([add!(set_changes!(f))], seconds, hold, ease)
    end
    LAST[], LAST_FIGURE[] = draw, f
    return COUNT[]
end
"Several steps in one movement: `draw(f, share)` for `count` shares up to 1. For what doesn't move on straight lines."
function sweep!(draw, count; seconds = 2.5, hold = 1.5, ease = "smooth")
    figures = [figure_of(f -> draw(f, k / count)) for k in 1:count]
    beat!(add!.(set_changes!.(figures)), seconds, hold, ease)
    LAST[], LAST_FIGURE[] = f -> draw(f, 1.0), figures[end]
    return
end

"""
Change `figure` as `play!` of WgpuMakie does, but for the presentation instead of a window: save the figure before and after `change!`. The picture then stands
still for `hold` seconds. A `step!` has to follow, because the figure is not drawn by a function.
"""
function play!(change!, figure, shader = Shader(); duration = 1, hold = 0, ease = "smooth")
    beat!([add!(figure)], 0, 0)
    WgpuMakie.play!(change!, figure, shader)
    beat!([add!(figure)], duration, hold, ease)
    LAST_FIGURE[] = figure
    return
end

"Write the list of the slides, for the page. Each has a picture, which is the number of a step, and beats: the steps that it goes through, for how many seconds, and how long the picture then stands still."
function write_slides()
    foreach(s -> s.picture == 0 && (s.picture = s.beats[end].steps[end]), SLIDES)
    JSON.json(joinpath(FOLDER, "slides.json"), SLIDES)
    WgpuMakie.join_viewer(joinpath(FOLDER, "arrays", "viewer.js"), joinpath(dirname(FOLDER), "viewer.js"))
    println(COUNT[], " steps, ", sum(sum(b.seconds + b.hold for b in s.beats) for s in SLIDES), " s")
    return
end

# Draw the plots of `plots.jl` with WgpuMakie, compare the pictures, and print one line for each plot.
#
#     include("test/stress/run.jl")
#     stress_test()                       # all plots
#     stress_test("terrain", "swarm")     # some of them
#
# README.md explains the environment, the options and the output.
#
# Each plot has some of these judges:
#
#   fresh   The figure lives through all steps in one screen, and the renderer keeps what it knows from
#           frame to frame. After each step, its picture has to equal that of a new figure with the same
#           data in a new screen. A new screen draws every opaque piece in its first frame, because it
#           knows no last frame. Each step is drawn twice, since a fault can last a single frame or start
#           only in the second one.
#   split   The same figure with its large plots cut into plots that are too small for the renderer to
#           leave out hidden pieces. This picture has to be the same too.
#   cairo   CairoMakie draws the same figure.
#   check   A test of the picture that belongs to the plot.
#   julia   With the option `julia = true`, the Julia viewer draws the same figure after each step. It keeps what it
#           knows from step to step, and its picture has to equal that of a Julia viewer that starts anew, and to
#           look like that of the Rust viewer.

# The renderer leaves out hidden pieces only in larger plots. The stress plots have about 60,000 pieces, so that a run
# takes minutes. The renderer reads this limit when it draws for the first time.
get!(ENV, "WGPUMAKIE_FEWEST_PIECES", "50000")

using WgpuMakie, CairoMakie, Makie
isdefined(@__MODULE__, :STRESS_PLOTS) || include("plots.jl")

# CairoMakie makes itself the active backend when it loads after WgpuMakie. `show_plot` needs WgpuMakie.
WgpuMakie.activate!()

const Picture = Matrix{Makie.Colors.RGB{Makie.Colors.FixedPointNumbers.N0f8}}

# The largest difference of a colour, from 0 to 255, that `fresh` and `split` accept. The same shaders
# draw the same numbers on the same graphics card, so opaque plots have to be equal in every bit. The
# renderer adds up transparent colours in 16-bit numbers. Their sum depends on the order, in which the
# parts of a cut plot come mixed with other plots, by about one part in 1,000 for each addition.
const TOLERANCE = 2

# `cairo` compares the averages of squares of 5 x 5 pixels, because the two backends smooth edges
# differently and may place a line or letter up to a pixel apart. A pixel differs if a colour of its
# average is off by more than a quarter of the range. A mark that is missing or has another colour gives a
# connected patch of such pixels, and the largest patch decides. A letter of 12 points has about 60
# pixels of ink, so smaller faults than that can go unnoticed.
# With `pixels = 2`, a letter has 4 times as many pixels, so the square and the patch grow with it.
const CAIRO_BLUR = 2
const CAIRO_DIFFERENCE = 0.25f0
const CAIRO_PATCH = 60

# The pixels for each unit of a figure, as on a screen with a high resolution if it is 2.
const PIXELS = Ref(1.0)

wgpu_screen(fig) = display(WgpuMakie.Screen(; visible = false, px_per_unit = PIXELS[]), fig.scene; figure = fig)
picture(screen)::Picture = copy(Makie.colorbuffer(screen))

function picture_of_new_figure(p, s; split = false)::Picture
    screen = wgpu_screen(p.draw(s; split).fig)
    try
        return picture(screen)
    finally
        close(screen)
    end
end

function cairo_picture(p, s)::Picture
    fig = p.draw(s).fig
    return copy(Makie.colorbuffer(fig; backend = CairoMakie, px_per_unit = PIXELS[]))
end

# The Julia viewer as it lives through the steps of a figure: what it was told, its core, and its host.
struct JuliaViewer
    description::WgpuMakie.Description
    core::WgpuMakie.ViewerCore.Viewer
    host::WgpuMakie.Desktop.Host
end
pixels_of(fig) = round.(Int, size(fig.scene) .* PIXELS[])
JuliaViewer(fig) = JuliaViewer(WgpuMakie.Description(), WgpuMakie.ViewerCore.Viewer(),
    WgpuMakie.Desktop.Host(julia_device(), WgpuMakie.Desktop.Picture(julia_device(), pixels_of(fig)...)))
const JULIA_DEVICE = Ref{WgpuMakie.Desktop.Device}()
julia_device() = isassigned(JULIA_DEVICE) ? JULIA_DEVICE[] : (JULIA_DEVICE[] = WgpuMakie.Desktop.device())

function picture(viewer::JuliaViewer, fig)::Picture
    bytes = viewer.host.arrays[1] = copy(WgpuMakie.describe!(viewer.description, fig))
    WgpuMakie.ViewerCore.read!(viewer.core, bytes, 1)
    ## The figure can change its size.
    width, height = pixels_of(fig)
    screen = viewer.host.screen
    (screen.width, screen.height) == (width, height) || (viewer.host.screen = WgpuMakie.Desktop.Picture(julia_device(), width, height))
    WgpuMakie.Desktop.run!(viewer.host, WgpuMakie.ViewerCore.draw!(viewer.core, width, height, Float32(PIXELS[])))
    return permutedims([eltype(Picture)((c[1:3] ./ 255)...) for c in WgpuMakie.Desktop.pixels(viewer.host.screen)])
end

channels(c) = (Float32(c.r), Float32(c.g), Float32(c.b))
difference(a, b) = maximum(abs.(channels(a) .- channels(b)))

# What differs between two pictures that should be equal, or "".
function compare_equal(a::Picture, b::Picture, loose)
    size(a) == size(b) || return "sizes $(size(a)) and $(size(b))"
    d = difference.(a, b)
    wrong = count(>((TOLERANCE + 0.5f0) / 255), d)
    return wrong <= loose ? "" : "$wrong pixels differ, by up to $(round(Int, 255maximum(d)))"
end

function blurred(img::Picture)
    reach = round(Int, CAIRO_BLUR * PIXELS[])
    h, w = size(img)
    values = [channels(c) for c in img]
    sums = accumulate((a, b) -> a .+ b, accumulate((a, b) -> a .+ b, map(v -> Float64.(v), values); dims = 1); dims = 2)
    at(i, j) = i < 1 || j < 1 ? (0.0, 0.0, 0.0) : sums[i, j]
    return map(CartesianIndices(img)) do I
        i, j = Tuple(I)
        a, b, c, d = max(i - reach, 1), min(i + reach, h), max(j - reach, 1), min(j + reach, w)
        Float32.((at(b, d) .- at(a - 1, d) .- at(b, c - 1) .+ at(a - 1, c - 1)) ./ ((b - a + 1) * (d - c + 1)))
    end
end

# The number of pixels in the largest connected patch of `wrong`.
function largest_patch(wrong::AbstractMatrix{Bool})
    left, largest = copy(wrong), 0
    for start in CartesianIndices(left)
        left[start] || continue
        stack, n = [start], 0
        left[start] = false
        while !isempty(stack)
            at = pop!(stack)
            n += 1
            for step in CartesianIndex.(((1, 0), (-1, 0), (0, 1), (0, -1)))
                next = at + step
                checkbounds(Bool, left, next) && left[next] || continue
                left[next] = false
                push!(stack, next)
            end
        end
        largest = max(largest, n)
    end
    return largest
end

function compare_similar(a::Picture, b::Picture)
    size(a) == size(b) || return (Inf, "sizes $(size(a)) and $(size(b))")
    wrong = map((x, y) -> maximum(abs.(x .- y)) > CAIRO_DIFFERENCE, blurred(a), blurred(b))
    patch = largest_patch(wrong)
    return patch, patch <= CAIRO_PATCH * PIXELS[]^2 ? "" : "a patch of $patch pixels differs"
end

# The two pictures next to each other, and then where they differ, in black.
function save_failure(folder, name, got::Picture, expected::Picture)
    path = joinpath(folder, name * ".png")
    if size(got) == size(expected)
        where = map((a, b) -> Makie.Colors.RGB{Makie.Colors.N0f8}(Makie.Colors.Gray(1 - min(4difference(a, b), 1))), got, expected)
        Makie.FileIO.save(path, hcat(got, expected, where))
    else
        Makie.FileIO.save(path, got)
        Makie.FileIO.save(joinpath(folder, name * "-expected.png"), expected)
    end
    return path
end

"""
    stress_test(names...; size = 1, pixels = 1, folder, julia = false, keep = false) -> number of plots that failed

Draw and compare the named plots, or all of them. `size` multiplies the number of points, and
`pixels` is the number of pixels for each unit of a figure. The pictures of
each failure go to `folder`: what the figure shows, what it should show, and where they differ. With `julia`, the
Julia viewer draws each step too. With `keep`, a picture of each step is saved.
"""
function stress_test(names...; size = 1, pixels = 1, folder = joinpath(tempdir(), "wgpumakie-stress"), julia = false, keep = false)
    PIXELS[] = pixels
    mkpath(folder)
    chosen = isempty(names) ? STRESS_PLOTS : find_plot.(names)
    results = try
        [run_plot(p; size, folder, julia, keep) for p in chosen]
    finally
        ## `run_plot` draws without a window, and `show_plot` needs one again.
        WgpuMakie.activate!(; visible = true, px_per_unit = Makie.automatic)
    end
    failed = count(!, results)
    println("\n$(length(chosen) - failed) of $(length(chosen)) plots passed.", failed == 0 ? "" : " Pictures of the failures: $folder")
    return failed
end

function run_plot(p::StressPlot; size, folder, julia, keep)
    WgpuMakie.activate!(; visible = false, px_per_unit = PIXELS[])
    faults = String[]
    largest = 0.0
    fault!(judge, k, what, got, expected) = push!(faults, "$judge, step $k: $what\n      $(save_failure(folder, "$(p.name)-$judge-$k", got, expected))")
    seconds = @elapsed try
        h = p.draw(p.state(0, size))
        screen = wgpu_screen(h.fig)
        viewer = screen.viewer
        julia_viewer = julia ? JuliaViewer(h.fig) : nothing
        try
            for k in 0:p.steps
                s = p.state(k, size)
                k == 0 || p.change!(h, s)
                first_frame, second_frame = picture(screen), picture(screen)
                ## A new viewer would know nothing of the last frame, and the test would prove nothing.
                screen.viewer === viewer && isopen(screen) || error("the screen started a new viewer")
                keep && Makie.FileIO.save(joinpath(folder, "$(p.name)-$k.png"), second_frame)
                k in p.unjudged && continue
                if :fresh in p.judges
                    expected = picture_of_new_figure(p, s)
                    for (frame, got) in (("fresh", first_frame), ("fresh2", second_frame))
                        what = compare_equal(got, expected, p.loose)
                        isempty(what) || fault!(frame, k, what, got, expected)
                    end
                end
                if :split in p.judges
                    expected = picture_of_new_figure(p, s; split = true)
                    for (frame, got) in (("split", first_frame), ("split2", second_frame))
                        what = compare_equal(got, expected, p.loose)
                        isempty(what) || fault!(frame, k, what, got, expected)
                    end
                end
                if :cairo in p.judges && k in p.cairo_steps
                    expected = cairo_picture(p, s)
                    patch, what = compare_similar(second_frame, expected)
                    largest = max(largest, patch)
                    isempty(what) || fault!("cairo", k, what, second_frame, expected)
                end
                if julia
                    got = picture(julia_viewer, h.fig)
                    what = compare_equal(got, picture(JuliaViewer(h.fig), h.fig), 0)
                    isempty(what) || fault!("julia-fresh", k, what, got, picture(JuliaViewer(h.fig), h.fig))
                    _, what = compare_similar(got, second_frame)
                    isempty(what) || fault!("julia", k, what, got, second_frame)
                end
                if :check in p.judges
                    what = p.check(second_frame, s)
                    isempty(what) || fault!("check", k, what, second_frame, second_frame)
                end
            end
        finally
            close(screen)
        end
    catch e
        push!(faults, "error: " * first(sprint(showerror, e), 600))
    end
    GC.gc()
    cairo = :cairo in p.judges ? ", largest patch that differs from CairoMakie: $(largest) pixels" : ""
    println(isempty(faults) ? "ok    " : "FAIL  ", rpad(p.name, 24), rpad(join(p.judges, " "), 20), "$(p.steps + 1) steps, $(round(seconds; digits = 1)) s", cairo)
    foreach(f -> println("    ", f), faults)
    flush(stdout)
    return isempty(faults)
end

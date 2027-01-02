# Animations: the graphics card has to compute what the same functions compute in Julia. An animation never changes the arrays in Julia, so the
# expected picture is that of a figure whose plots have the arrays that the functions gave in Julia.
using WebGPU
using WgpuMakie: Add, Animation, Description, Each, Desktop, Shader, describe!

const CARD = Desktop.device()

# A figure as a window or a browser shows it: `film(time)` is its picture at that time, and `film()` tells it what changed in the figure.
struct Film
    fig::Figure
    description::Description
    drawing::Desktop.Figure
    picture::Desktop.Picture
end
function Film(fig)
    picture = Desktop.Picture(CARD, size(fig.scene)...)
    film = Film(fig, Description(; transitions = true), Desktop.Figure(CARD, picture), picture)
    film()
    return film
end
function (film::Film)()
    Desktop.tell!(film.drawing, copy(describe!(film.description, film.fig)), film.description.new_arrays)
    return
end
function (film::Film)(time)
    Desktop.draw_now!(film.drawing, film.picture, time, 1)
    return copy(Desktop.pixels(film.picture))
end
# Whether at most one pixel in a thousand differs much. A transition rounds places in another way.
is_near(a, b) = count(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) > 60, zip(a, b)) < length(a) / 1000
picture_of(fig) = Film(fig)(0)

# What the functions of an animation compute in Julia: all entries of the arrays that `step` returns.
function computed(step, now)
    indices(i::Integer) = (i,)
    indices(i::CartesianIndex) = Tuple(i)
    sides = hasmethod(step, Tuple{typeof(now), Int32, Int32}) ? 2 : 1
    array = first(array for array in now if array isa AbstractArray{<:Any, sides} && !(array isa Vec))
    values = [step(now, Int32.(indices(i))...) for i in (sides == 1 ? eachindex(array) : CartesianIndices(array))]
    return merge(now, NamedTuple(name => map(value -> value[name], values) for name in keys(first(values))))
end
after(now, steps...) = foldl((now, step) -> computed(step, now), steps; init = now)

function dots(positions; settings...)
    fig = Figure(size = (200, 200))
    plot = scatter!(Axis(fig[1, 1]; limits = (0, 1, 0, 1)), positions; markersize = 12, settings...)
    return fig, plot
end

# The points move, and come back on the other side.
drift(now, i) = (; positions = mod.(now.positions[i] + now.velocity, 1.0f0))
# Each point gets the middle between itself and the next.
gather(now, i) = (; positions = (now.positions[i] + now.positions[mod1(i + 1, length(now.positions))]) / 2)
# A sine would differ in its last digits.
on_a_curve(now, i) = (x = Float32(i) / length(now.positions); (; positions = Point2f(x, 4 * x * (1 - x))))
# Two arrays at once, one of which only the animation has.
fall(now, i) = (; positions = now.positions[i] + now.speed[i], speed = now.speed[i] + Vec2f(0, -0.002))
by_height(now, i) = (; color = now.positions[i][2])
# Heat that spreads over a grid, which the points show with their colors.
function spread(now, x, y)
    width, height = size(now.heat)
    heat(x, y) = now.heat[mod1(x, width), mod1(y, height)]
    return (; heat = heat(x, y) + 0.2f0 * (heat(x - 1, y) + heat(x + 1, y) + heat(x, y - 1) + heat(x, y + 1) - 4 * heat(x, y)))
end
show_heat(now, i) = (; color = now.heat[mod1(i, 8), (i - 1) ÷ 8 + 1])
# How many points are in each tenth of the axis, which their colors show.
empty_cells(now, x, y) = (; counts = (Int32(0), Int32(0)))
count_points(now, i) = (; counts = (Add((column(now, i), 1), (Int32(1), Int32(i))), Add((column(now, i), 2), (Int32(2), Int32(0)))))
show_counts(now, i) = (; color = Float32(sum(now.counts[column(now, i), 1]) + now.counts[column(now, i), 2][1]))
column(now, i) = clamp(floor(Int32, 10 * now.positions[i][1]) + Int32(1), Int32(1), Int32(10))

# Let `steps` compute the arrays of a plot.
animate(fig, plot, steps...; settings...) = WgpuMakie.play!(fig, Shader(plot => Animation(; elements = steps, settings...)))

@testset "Animations" begin
    points = [Point2f(mod(0.37i, 1), mod(0.61i, 1)) for i in 1:40]
    velocity = Vec2f(0.03, -0.02)

    @testset "The graphics card computes the same as Julia" begin
        fig, plot = dots(points)
        animate(fig, plot, drift, gather; parameters = (; velocity))
        film = Film(fig)
        @test film(0) == picture_of(dots(points)[1])
        now = after((; positions = points, velocity), repeat([drift, gather], 3)...)
        @test film(3 / 60) == picture_of(dots(now.positions)[1])
        @test plot.positions[] == points
    end

    @testset "A step that comes several times runs several times" begin
        fig, plot = dots(points)
        animate(fig, plot, drift, drift, drift; parameters = (; velocity))
        film = Film(fig)
        film(0)
        @test film(1 / 60) == picture_of(dots(after((; positions = points, velocity), drift, drift, drift).positions)[1])
    end

    @testset "It runs at its rate, whatever the time between two frames" begin
        pictures = map((0:(1 / 60):0.5, 0:0.07:0.5)) do times
            fig, plot = dots(points)
            animate(fig, plot, drift; parameters = (; velocity), rate = 30)
            film = Film(fig)
            foreach(film, times)
            film(0.5)
        end
        @test pictures[1] == pictures[2] == picture_of(dots(after((; positions = points, velocity), fill(drift, 15)...).positions)[1])
    end

    @testset "It runs at its rate in a video" begin
        fig, plot = dots(points)
        animate(fig, plot, drift; parameters = (; velocity), rate = 10)
        video = VideoStream(fig; framerate = 5, px_per_unit = 1)
        foreach(_ -> recordframe!(video), 1:3)
        ## The fourth frame, 0.6 s after the start.
        now = after((; positions = points, velocity), fill(drift, 6)...)
        @test Makie.colorbuffer(video.screen, Makie.GLNative) == Makie.colorbuffer(dots(now.positions)[1], Makie.GLNative; px_per_unit = 1)
    end

    @testset "The graphics card computes the first values" begin
        fig, plot = dots(points)
        animate(fig, plot, drift; start = on_a_curve, parameters = (; velocity))
        film = Film(fig)
        first = after((; positions = points, velocity), on_a_curve)
        @test film(0) == picture_of(dots(first.positions)[1])
        @test film(2 / 60) == picture_of(dots(after(first, drift, drift).positions)[1])
        ## The browser or window doesn't load what the graphics card computes.
        fig, plot = dots(rand(Point2f, 100_000))
        animate(fig, plot, drift; start = on_a_curve, parameters = (; velocity))
        @test sum(sizeof, values((description = Description(); describe!(description, fig); description.new_arrays)); init = 0) < 100_000
    end

    @testset "The limits of a part of a plot are those of the points on the screen" begin
        fig, plot = dots(points)
        animate(fig, plot, drift; start = on_a_curve, parameters = (; velocity))
        Makie.colorbuffer(fig)
        box = WgpuMakie.data_limits(plot, 0.21 .. 0.61)
        inside = filter(p -> 0.21 <= p[1] <= 0.61, after((; positions = points, velocity), on_a_curve).positions)
        @test minimum(box)[Vec(1, 2)] ≈ minimum(Rect2f(inside)) && maximum(box)[Vec(1, 2)] ≈ maximum(Rect2f(inside))
    end

    @testset "Arrays of the animation, and colors" begin
        speed = [Vec2f(0.01 * sin(i), 0.01) for i in 1:40]
        colored(positions, color) = dots(positions; color, colorrange = (0, 1), colormap = :viridis)
        fig, plot = colored(points, zeros(Float32, 40))
        animate(fig, plot, fall, by_height; state = (; speed))
        film = Film(fig)
        film(0)
        now = after((; positions = points, color = zeros(Float32, 40), speed), repeat([fall, by_height], 3)...)
        @test film(3 / 60) == picture_of(colored(now.positions, now.color)[1])
    end

    @testset "A grid" begin
        heat = Float32[x == 3 && y == 2 ? 1 : 0 for x in 1:8, y in 1:5]
        colored(color) = dots(points; color, colorrange = (0, 0.3), colormap = :viridis)
        fig, plot = colored(zeros(Float32, 40))
        animate(fig, plot, spread, spread, show_heat; state = (; heat))
        film = Film(fig)
        film(0)
        now = after((; positions = points, color = zeros(Float32, 40), heat), repeat([spread, spread, show_heat], 2)...)
        @test film(2 / 60) == picture_of(colored(now.color)[1])
    end

    @testset "Many points add to one entry" begin
        colored(color) = dots(points; color, colorrange = (0, 200), colormap = :viridis)
        fig, plot = colored(zeros(Float32, 40))
        animate(fig, plot, empty_cells, Each(:positions, count_points), show_counts; state = (; counts = fill((Int32(5), Int32(5)), 10, 2)))
        film = Film(fig)
        film(0)
        columns = [column((; positions = points), i) for i in 1:40]
        @test film(2 / 60) == picture_of(colored([Float32(sum(k -> 3 + k, findall(==(c), columns))) for c in columns])[1])
        @test_throws ArgumentError animate(fig, plot, count_points; state = (; counts = fill((Int32(5), Int32(5)), 10, 2)))
    end

    @testset "It goes on after a change of the figure" begin
        fig, plot = dots(points)
        speed = Observable(velocity)
        animate(fig, plot, drift; parameters = (; velocity = speed))
        film = Film(fig)
        film(0), film(2 / 60)
        now = after((; positions = points, velocity), drift, drift)
        plot.color = :red
        limits!(fig.content[1], 0, 2, 0, 2)
        film()
        expected, _ = dots(now.positions; color = :red)
        limits!(expected.content[1], 0, 2, 0, 2)
        @test film(2 / 60) == picture_of(expected)

        speed[] = Vec2f(0.1, 0)
        film()
        now = after(merge(now, (; velocity = Vec2f(0.1, 0))), drift)
        expected, _ = dots(now.positions; color = :red)
        limits!(expected.content[1], 0, 2, 0, 2)
        @test film(3 / 60) == picture_of(expected)
    end

    ## Of a large plot, only the nearest marker at each place is drawn, and which one that is changes when the markers move.
    @testset "The markers of a large plot move: $marker" for marker in (Rect, Makie.FastPixel())
        count = 300_000
        wave = [Point2f(x, 0.5 + 0.3 * sinpi(4x) + 0.05 * sinpi(2 * mod(0.618034i, 1))) for (i, x) in enumerate(range(0, 1; length = count))]
        fig, plot = dots(wave; marker, markersize = 2)
        animate(fig, plot, drift; parameters = (; velocity))
        film = Film(fig)
        foreach(film, (0, 1 / 60, 2 / 60))
        expected = Film(dots(after((; positions = wave, velocity), fill(drift, 3)...).positions; marker, markersize = 2)[1])
        expected(0)
        @test film(3 / 60) == expected(0)
    end

    @testset "Another animation and a plot less" begin
        fig, plot = dots(points)
        animate(fig, plot, drift; parameters = (; velocity))
        film = Film(fig)
        film(0), film(2 / 60)
        animate(fig, plot, gather)
        film()
        film(3 / 60)
        @test film(4 / 60) == picture_of(dots(after((; positions = points), gather).positions)[1])
        delete!(fig.content[1], plot)
        film()
        empty, plot = dots(points)
        delete!(empty.content[1], plot)
        @test film(5 / 60) == picture_of(empty)
    end

    @testset "A transition from a plot to its animation, and back" begin
        fig, plot = dots(points)
        film = Film(fig)
        film(0)
        change!(change) = (change(); film.description.play = (1, Float32[0, 1]); empty!(film.description.names); film())
        playing = Ref{Any}()
        change!(() -> playing[] = animate(fig, plot, drift; start = on_a_curve, parameters = (; velocity = Vec2f(0.01, 0)), rate = 8))
        film(0), film(0)
        ## The animation goes on during the transition, which is halfway between the points and where the animation has them.
        halfway(a, b) = (a .+ b) ./ 2
        now = foldl((now, _) -> computed(drift, now), 1:4; init = after((; positions = points, velocity = Vec2f(0.01, 0)), on_a_curve))
        @test is_near(film(0.5), picture_of(dots(halfway(points, now.positions))[1]))
        now = after(now, drift, drift, drift, drift)
        film(0.75)
        @test film(1.0) == picture_of(dots(now.positions)[1])
        change!(() -> close(playing[]))
        film(1.0), film(1.0)
        @test is_near(film(1.5), picture_of(dots(halfway(points, now.positions))[1]))
        @test film(2.1) == picture_of(dots(points)[1])
    end

    @testset "A figure is freed with its animation when nobody uses it any more" begin
        @noinline forgotten() = ((fig, plot) = dots(points); animate(fig, plot, drift; parameters = (; velocity)); WeakRef(plot))
        plots = [forgotten() for _ in 1:10]
        ## Julia can still have the last figure somewhere, but not all of them.
        @test eventually(() -> (GC.gc(); count(plot -> !isnothing(plot.value), plots) <= 1))
    end

    @testset "What can't run says why" begin
        fig, plot = dots(points)
        speed = 0.1f0
        @test_throws ArgumentError animate(fig, plot, (now, i) -> (; positions = now.positions[i] .+ speed))
        @test_throws ArgumentError animate(fig, plot, (now, i) -> now.positions[i])
        @test_throws ArgumentError animate(fig, plot, (now, i) -> (; speed = now.positions[i]))
        @test_throws ArgumentError animate(fig, plot, drift; state = (; velocity = zeros(3)))
        ## Nine arrays: eight that it reads, and the new one. A browser allows eight.
        many = NamedTuple{ntuple(k -> Symbol(:extra, k), 8)}(ntuple(_ -> zeros(Float32, 40), 8))
        @test_throws ArgumentError animate(fig, plot, (now, i) -> (; extra1 = sum(ntuple(k -> now[k + 1][i], 8))); state = many)
        @test_throws ArgumentError animate(fig, plot, (now, i) -> (; positions = now.positions[i] .+ now.speed))
        changing = Observable{Any}(0.1)
        animate(fig, plot, (now, i) -> (; positions = now.positions[i] .+ now.changing); parameters = (; changing))
        @test_throws ArgumentError changing[] = velocity
    end
end

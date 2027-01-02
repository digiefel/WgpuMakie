# Transitions with a step: the graphics card has to compute what the same function computes in Julia. So the expected picture is that of a figure whose
# plot has the arrays that the function gave in Julia, and nothing moves in it.
using WebGPU
using WgpuMakie: Shader, Shaders, Transition

# Half of a circle, on which a point gets from its first to its second place.
function on_an_arc(before, after, moment, i)
    from, to = before.positions[i], after.positions[i]
    way, up = (to - from) / 2, after.height * sinpi(moment)
    return (; positions = from + way * (1 - cospi(moment)) + Vec3f(-up * way[2], up * way[1], 0))
end
straight(before, after, moment, i) = (; positions = before.positions[i] * (1 - moment) + after.positions[i] * moment)
# Two arrays at once. The sizes are those of the first figure until the end, and red and blue change places.
swap(before, after, moment, i) = (; markersize = before.markersize[i], color = Vec4f(after.color[i][3], 0, after.color[i][1], 1))

# What a step gets in Julia for a plot in two figures.
function state(plot; arrays...)
    camera, data_positions = Mat4f(Makie.parent_scene(plot).camera.projectionview[]), [Point3f(p..., (length(p) == 2 ? (0,) : ())...) for p in plot[1][]]
    places = [camera * Point4f(point..., 1) for point in data_positions]
    return (; positions = [Point3f(place[1:3] / place[4]) for place in places], data_positions, camera, arrays...)
end
# Let `elements` move a plot from another figure to this one.
moves_by(fig, plot, elements; settings...) = WgpuMakie.set_transitions!(fig, Shader(plot => Transition(; elements, settings...)))
# The picture of points at places in the picture of a scene with 200 x 200 pixels.
function at_places(places; settings...)
    fig = Figure(size = (200, 200))
    scatter!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 200), camera = campixel!), [Point2f(100 * (p[1] + 1), 100 * (p[2] + 1)) for p in places]; settings...)
    return picture(fig)
end
function in_a_scene(points, limits; settings...)
    fig = Figure(size = (200, 200))
    scene = Scene(fig.scene; viewport = Rect2i(0, 0, 200, 200), camera = cam2d!)
    plot = scatter!(scene, points; settings...)
    update_cam!(scene, limits)
    return fig, plot
end
# The next frame of a video, as `picture` gives it.
next_frame(video) = [round.(UInt8, 255 .* (Makie.red(c), Makie.green(c), Makie.blue(c))) for c in reverse(Makie.colorbuffer(video.screen, Makie.GLNative); dims = 2)]
# Whether at most one pixel in a thousand differs much: a transition rounds places in another way.
looks_like(a, b) = count(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) > 60, zip(a, b)) < length(a) / 1000

@testset "Transitions with a step" begin
    points = [Point2f(mod(0.37i, 1), mod(0.61i, 1)) for i in 1:40]
    others = [Point2f(10 * mod(0.23i, 1), 10 * mod(0.79i, 1)) for i in 1:40]
    dots(points, limits; settings...) = in_a_scene(points, limits; markersize = 12, settings...)

    @testset "The graphics card computes the same as Julia, between two figures with other units" begin
        first, one = dots(points, Rect2f(0, 0, 1, 1))
        second, other = dots(others, Rect2f(0, 0, 10, 10))
        moves_by(second, other, on_an_arc; parameters = (; height = 0.5))
        at = transition(first, second)
        for moment in (0.25f0, 0.7f0)
            @test looks_like(copy(at(moment)), at_places([on_an_arc(state(one), state(other; height = 0.5f0), moment, i).positions for i in 1:40]; markersize = 12))
        end
        @test copy(at(0)) == picture(first)
        @test at(1) == picture(second)
    end

    @testset "The straight way is that of a transition without a step" begin
        first, _ = dots(points, Rect2f(0, 0, 1, 1))
        second, other = dots(others, Rect2f(0, 0, 10, 10))
        expected = copy(transition(first, second)(0.4))
        moves_by(second, other, straight)
        @test looks_like(copy(transition(first, second)(0.4)), expected)
    end

    @testset "From points in space to points on a plane" begin
        first = Figure(size = (200, 200))
        space = Scene(first.scene; viewport = Rect2i(0, 0, 200, 200), camera = cam3d!)
        cloud = [Point3f(cos(i), sin(i), mod(0.3i, 1)) for i in 1:40]
        one = scatter!(space, cloud; markersize = 12)
        update_cam!(space, Vec3f(4, 3, 2), Vec3f(0))
        second, other = dots(others, Rect2f(0, 0, 10, 10))
        moves_by(second, other, straight)
        @test looks_like(copy(transition(first, second)(0.5)), at_places([straight(state(one), state(other), 0.5f0, i).positions for i in 1:40]; markersize = 12))
    end

    @testset "Other arrays, while the positions are mixed as always" begin
        ends = (Rect2f(0, 0, 1, 1), Rect2f(0, 0, 1, 1))
        first, _ = dots(points, ends[1]; markersize = fill(8, 40), color = fill(:lime, 40), marker = :rect)
        second, other = dots(points, ends[2]; markersize = fill(20, 40), color = [isodd(i) ? :red : :blue for i in 1:40], marker = :rect)
        moves_by(second, other, swap)
        ## The step can return colors that are see-through, so its markers have the soft edges of such markers.
        expected, _ = dots(points, ends[1]; markersize = 8, color = [(isodd(i) ? :blue : :red, 0.999) for i in 1:40], marker = :rect)
        @test looks_like(copy(transition(first, second)(0.5)), picture(expected))
    end

    @testset "A single size for all markers" begin
        grow(before, after, moment, i) = (; markersize = after.markersize[i] * moment * after.sides[2])
        first, _ = dots(points, Rect2f(0, 0, 1, 1))
        second, other = dots(points, Rect2f(0, 0, 1, 1))
        moves_by(second, other, grow; parameters = (; sides = (1.0, 4.0)))
        @test looks_like(copy(transition(first, second)(0.5)), picture(dots(points, Rect2f(0, 0, 1, 1); markersize = 24)[1]))
    end

    @testset "A line with fewer points" begin
        line(xs, ys) = (fig = Figure(size = (200, 200)); (fig, lines!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 200), camera = campixel!), xs, ys; linewidth = 6, color = :black)))
        first, _ = line([0, 200], [40, 40])
        second, other = line(0:20:200, fill(160, 11))
        moves_by(second, other, straight)
        @test looks_like(copy(transition(first, second)(0.5)), picture(line([0, 200], [100, 100])[1]))
    end

    @testset "`play!` moves a plot by its function, and another parameter changes the way" begin
        fig, plot = dots(points, Rect2f(0, 0, 1, 1))
        player, before, height = Player(fig), state(plot), Observable(0.0)
        moves_by(fig, plot, on_an_arc; parameters = (; height))
        play!(() -> plot[1] = reverse(points), player)
        see(player, 0), see(player, 0)
        places() = [on_an_arc(before, state(plot; height = Float32(height[])), 0.5f0, i).positions for i in 1:40]
        @test looks_like(copy(see(player, 0.5)), at_places(places(); markersize = 12))
        height[] = 0.4
        tell!(player)
        @test looks_like(copy(see(player, 0.5)), at_places(places(); markersize = 12))
        @test see(player, 1.1) == picture(fig)
    end

    @testset "A plot keeps the way that its `play!` gave it while another `play!` changes other plots, $when" for (when, other_shader) in (
            ("which have no function", plot -> Shader(Shaders.Fade)),
            ("which have one", plot -> Shader(Scatter => Transition(elements = straight))),
        )
        fig, plot = dots(points, Rect2f(0, 0, 1, 1))
        other = scatter!(Makie.parent_scene(plot), [Point2f(0.5)]; markersize = 3, visible = false)
        before, height = state(plot), 0.3
        video = VideoStream(fig; framerate = 10, px_per_unit = 1)
        WgpuMakie.play!(() -> plot[1] = reverse(points), fig, Shader(plot => Transition(elements = on_an_arc, parameters = (; height))); duration = 1)
        foreach(_ -> recordframe!(video), 1:2)
        WgpuMakie.play!(() -> other.markersize = 4, fig, other_shader(other); duration = 0.2)
        foreach(_ -> recordframe!(video), 1:3)
        seen = next_frame(video)
        places = [on_an_arc(before, state(plot; height = Float32(height)), 0.5f0, i).positions for i in 1:40]
        @test looks_like(seen, map(c -> c[1:3], at_places(places; markersize = 12)))
        ## The next one without a function moves it on a straight way.
        foreach(_ -> recordframe!(video), 1:6)
        WgpuMakie.play!(() -> plot[1] = points, fig; duration = 0.2)
        recordframe!(video)
        halfway = [(a + b) / 2 for (a, b) in zip(points, reverse(points))]
        seen = next_frame(video)
        @test looks_like(seen, map(c -> c[1:3], picture(dots(halfway, Rect2f(0, 0, 1, 1))[1])))
    end

    @testset "A function moves what appears and what disappears" begin
        ## The points come from above, and go there.
        fly(before, after, moment, i) = (; positions = after.positions[i] + Vec3f(0, (1 - after.presence[i]) * moment + (1 - before.presence[i]) * (1 - moment), 0), presence = 1.0f0)
        first, one = dots(points, Rect2f(0, 0, 1, 1))
        moves_by(first, one, fly)
        lifted(plot) = [p + Vec3f(0, 0.5, 0) for p in state(plot).positions]
        empty = Figure(size = (200, 200))
        update_cam!(Scene(empty.scene; viewport = Rect2i(0, 0, 200, 200), camera = cam2d!), Rect2f(0, 0, 1, 1))
        @test looks_like(copy(transition(first, empty)(0.5)), at_places(lifted(one); markersize = 12))
        @test looks_like(copy(transition(empty, first)(0.5)), at_places(lifted(one); markersize = 12))
    end

    @testset "The letters of a text move" begin
        texts(place) = (fig = Figure(size = (200, 200)); (fig, text!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 200), camera = campixel!), place, 100; text = "Text", fontsize = 40)))
        (first, _), (second, other) = texts(20), texts(100)
        moves_by(second, other, straight)
        @test looks_like(copy(transition(first, second)(0.5)), picture(texts(60)[1]))
    end

    @testset "What can't run says why" begin
        fig, plot = dots(points, Rect2f(0, 0, 1, 1))
        height = 0.1f0
        @test_throws ArgumentError moves_by(fig, plot, (before, after, moment, i) -> (; positions = before.positions[i] * height))
        @test_throws ArgumentError moves_by(fig, plot, (before, after, moment, i) -> before.positions[i])
        @test_throws ArgumentError moves_by(fig, plot, (before, after, moment, i) -> (; color = Vec4f(1)))
        @test_throws ArgumentError moves_by(fig, plot, (before, after, moment, i) -> (; markersize = Vec2f(before.rotation[i])))
        @test_throws ArgumentError moves_by(fig, plot, (now, i) -> (; positions = now.positions[i]))
        @test_throws ArgumentError moves_by(fig, plot, straight; parameters = (; presence = 1))
        @test_throws ArgumentError moves_by(fig, mesh!(Makie.parent_scene(plot), Rect2f(0, 0, 1, 1)), straight)
    end
end

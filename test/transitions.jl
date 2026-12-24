# Transitions with a step: the graphics card has to compute what the same function computes in Julia. So the expected picture is that of a figure whose
# plot has the arrays that the function gave in Julia, and nothing moves in it.
using WebGPU
using WgpuMakie: change_by!, change_parameters!, in_picture

# Half of a circle, on which a point gets from its first to its second place.
function on_an_arc(now, i)
    from, to = in_picture(now.first, now.first.positions[i]), in_picture(now.second, now.second.positions[i])
    way, up = (to - from) / 2, now.height * sinpi(now.moment)
    return (; positions = from + way * (1 - cospi(now.moment)) + Vec3f(-up * way[2], up * way[1], 0))
end
straight(now, i) = (; positions = in_picture(now.first, now.first.positions[i]) * (1 - now.moment) + in_picture(now.second, now.second.positions[i]) * now.moment)
# Two arrays at once. The sizes are those of the first figure until the end, and red and blue change places.
swap(now, i) = (; markersize = now.first.markersize[i], color = Vec4f(now.second.color[i][3], 0, now.second.color[i][1], 1))

# What a step gets in Julia for a plot in two figures.
camera_of(plot) = Mat4f(Makie.parent_scene(plot).camera.projectionview[])
state(plot; arrays...) = (; positions = [Point3f(p..., 0) for p in plot[1][]], camera = camera_of(plot), arrays...)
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
# Whether at most one pixel in a thousand differs much: a transition rounds places in another way.
looks_like(a, b) = count(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) > 60, zip(a, b)) < length(a) / 1000

@testset "Transitions with a step" begin
    points = [Point2f(mod(0.37i, 1), mod(0.61i, 1)) for i in 1:40]
    others = [Point2f(10 * mod(0.23i, 1), 10 * mod(0.79i, 1)) for i in 1:40]
    dots(points, limits; settings...) = in_a_scene(points, limits; markersize = 12, settings...)

    @testset "The graphics card computes the same as Julia, between two figures with other units" begin
        first, one = dots(points, Rect2f(0, 0, 1, 1))
        second, other = dots(others, Rect2f(0, 0, 10, 10))
        change_by!(other, on_an_arc; parameters = (; height = 0.5))
        at = transition(first, second)
        for moment in (0.25f0, 0.7f0)
            now = (; first = state(one), second = state(other), moment, height = 0.5f0)
            @test looks_like(copy(at(moment)), at_places([on_an_arc(now, i).positions for i in 1:40]; markersize = 12))
        end
        @test copy(at(0)) == picture(first)
        @test at(1) == picture(second)
    end

    @testset "The straight way is that of a transition without a step" begin
        first, _ = dots(points, Rect2f(0, 0, 1, 1))
        second, other = dots(others, Rect2f(0, 0, 10, 10))
        expected = copy(transition(first, second)(0.4))
        change_by!(other, straight)
        @test looks_like(copy(transition(first, second)(0.4)), expected)
    end

    @testset "From points in space to points on a plane" begin
        first = Figure(size = (200, 200))
        space = Scene(first.scene; viewport = Rect2i(0, 0, 200, 200), camera = cam3d!)
        cloud = [Point3f(cos(i), sin(i), mod(0.3i, 1)) for i in 1:40]
        one = scatter!(space, cloud; markersize = 12)
        update_cam!(space, Vec3f(4, 3, 2), Vec3f(0))
        second, other = dots(others, Rect2f(0, 0, 10, 10))
        change_by!(other, straight)
        now = (; first = (; positions = cloud, camera = camera_of(one)), second = state(other), moment = 0.5f0)
        @test looks_like(copy(transition(first, second)(0.5)), at_places([straight(now, i).positions for i in 1:40]; markersize = 12))
    end

    @testset "Other arrays, while the positions are mixed as always" begin
        ends = (Rect2f(0, 0, 1, 1), Rect2f(0, 0, 1, 1))
        first, _ = dots(points, ends[1]; markersize = fill(8, 40), color = fill(:lime, 40), marker = :rect)
        second, other = dots(points, ends[2]; markersize = fill(20, 40), color = [isodd(i) ? :red : :blue for i in 1:40], marker = :rect)
        change_by!(other, swap)
        expected, _ = dots(points, ends[1]; markersize = 8, color = [isodd(i) ? :blue : :red for i in 1:40], marker = :rect)
        @test looks_like(copy(transition(first, second)(0.5)), picture(expected))
    end

    @testset "A single size for all markers" begin
        grow(now, i) = (; markersize = now.second.markersize[i] * now.moment * now.sides[2])
        first, _ = dots(points, Rect2f(0, 0, 1, 1))
        second, other = dots(points, Rect2f(0, 0, 1, 1))
        change_by!(other, grow; parameters = (; sides = (1.0, 4.0)))
        @test looks_like(copy(transition(first, second)(0.5)), picture(dots(points, Rect2f(0, 0, 1, 1); markersize = 24)[1]))
    end

    @testset "A line with fewer points" begin
        line(xs, ys) = (fig = Figure(size = (200, 200)); (fig, lines!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 200), camera = campixel!), xs, ys; linewidth = 6, color = :black)))
        first, _ = line([0, 200], [40, 40])
        second, other = line(0:20:200, fill(160, 11))
        change_by!(other, straight)
        @test looks_like(copy(transition(first, second)(0.5)), picture(line([0, 200], [100, 100])[1]))
    end

    @testset "`play!` moves a plot by its step, and another parameter changes the way" begin
        fig, plot = dots(points, Rect2f(0, 0, 1, 1))
        player = Player(fig)
        way = change_by!(plot, on_an_arc; parameters = (; height = 0.0))
        before = state(plot)
        play!(() -> plot[1] = reverse(points), player)
        see(player, 0), see(player, 0)
        now(height) = (; first = before, second = state(plot), moment = 0.5f0, height)
        @test looks_like(copy(see(player, 0.5)), at_places([on_an_arc(now(0.0f0), i).positions for i in 1:40]; markersize = 12))
        change_parameters!(way; height = 0.4)
        tell!(player)
        @test looks_like(copy(see(player, 0.5)), at_places([on_an_arc(now(0.4f0), i).positions for i in 1:40]; markersize = 12))
        @test see(player, 1.1) == picture(fig)
    end

    @testset "What can't run says why" begin
        _, plot = dots(points, Rect2f(0, 0, 1, 1))
        height = 0.1f0
        @test_throws ArgumentError change_by!(plot, (now, i) -> (; positions = now.first.positions[i] * height))
        @test_throws ArgumentError change_by!(plot, (now, i) -> now.first.positions[i])
        @test_throws ArgumentError change_by!(plot, (now, i) -> (; color = Vec4f(1)))
        @test_throws ArgumentError change_by!(plot, straight; parameters = (; moment = 1))
        @test_throws ArgumentError change_by!(mesh!(Makie.parent_scene(plot), Rect2f(0, 0, 1, 1)), straight)
    end
end

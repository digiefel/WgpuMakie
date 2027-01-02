# The screen: figures in windows and pictures, the user's input, and the plot at a place. On Linux, the
# tests need a display, such as Xvfb.
using Test
using WgpuMakie
import Grafico
using WgpuMakie: Desktop, Description, describe!, Screen
using WgpuMakie.Makie: Mouse, Keyboard
using WgpuMakie.Makie.Dates: DateTime, Day
using WgpuMakie.Makie.Random: Xoshiro

# Wait until `condition()` holds. The task that shows the windows runs in the meantime.
eventually(condition) = timedwait(() -> condition()::Bool, 20; pollint = 0.02) === :ok
# What the user does in the window of `screen`. Places are in pixels from the upper left corner, as the system gives them.
user!(screen, events...) = foreach(event -> Desktop.note!(screen.window, event), events)
# The place of a point of the data in the figure, from the lower left corner.
place(ax, x, y) = Makie.shift_project(ax.scene, Point2d(x, y))
function hover!(screen, ax, x, y)
    scale = screen.window.scale
    at = place(ax, x, y) .* scale
    user!(screen, Desktop.Moved(at[1], screen.window.height - at[2]))
end
is_red(color) = Makie.red(color) > 0.9 && Makie.green(color) < 0.1 && Makie.blue(color) < 0.1

@testset "The screen" begin
    WgpuMakie.activate!()

    @testset "A figure can be saved with smooth and with hard edges" begin
        fig = Figure(size = (100, 100))
        mesh!(Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = campixel!), [Point2f(10, 10), Point2f(90, 23), Point2f(30, 90)], [1 2 3]; color = :black)
        colors(; options...) = (save(file, fig; options...); length(unique(Makie.FileIO.load(file))))
        file = tempname() * ".png"
        @test colors() > 2
        @test colors(; fxaa = false) == 2
        @test colors() > 2
    end

    @testset "`save` writes the picture of a figure" begin
        fig = Figure(size = (200, 100))
        ax = Axis(fig[1, 1])
        scatter!(ax, [1], [1]; color = :red, markersize = 30)
        file = joinpath(mktempdir(), "figure.png")
        save(file, fig; px_per_unit = 2)
        seen = Makie.FileIO.load(file)
        @test size(seen) == (200, 400)
        x, y = place(ax, 1, 1)
        @test is_red(seen[200 - round(Int, 2y), round(Int, 2x)])
        @test !is_red(seen[200 - round(Int, 2y), round(Int, 2(x + 20))])
        ## `scatter` gives the figure together with its axis and its plot.
        save(file, scatter([1], [1]; figure = (; size = (200, 100))); px_per_unit = 2)
        @test size(Makie.FileIO.load(file)) == (200, 400)
    end

    @testset "A browser has the figure as the user zoomed it" begin
        fig = scatter(1:3)
        fig.axis.targetlimits[] = Rect2d(0, 0, 10, 10)
        save(tempname() * ".html", fig; update = false)
        @test fig.axis.finallimits[] == Rect2d(0, 0, 10, 10)
    end

    @testset "A picture shows an open menu" begin
        fig = Figure(size = (200, 200))
        menu = Menu(fig[1, 1]; options = ["one", "two", "three"])
        closed = Makie.colorbuffer(fig; px_per_unit = 1)
        menu.is_open = true
        @test Makie.colorbuffer(fig; px_per_unit = 1) != closed
    end

    @testset "A picture shows all changes after an attribute had a wrong value" begin
        fig = Figure(size = (200, 100))
        ax = Axis(fig[1, 1])
        first, second = (scatter!(ax, [x], [1]; color = :black, markersize = 20) for x in 1:2)
        picture() = Makie.colorbuffer(fig; px_per_unit = 1)
        colors(seen) = [seen[100 - round(Int, y), round(Int, x)] for (x, y) in place.(Ref(ax), 1:2, 1)]
        picture()
        first.color = :red
        second.color = :nonsense
        @test_throws Exception picture()
        second.color = :red
        @test all(is_red, colors(picture()))
        ## The same with pictures of other sizes, for each of which the screen makes a new one.
        second.color = :nonsense
        for px_per_unit in (2, 3)
            @test_throws Exception Makie.colorbuffer(fig; px_per_unit)
        end
        second.color = :red
        @test size(Makie.colorbuffer(fig; px_per_unit = 2)) == (200, 400)
        @test all(is_red, colors(picture()))
    end

    # The place of the lower left and of the upper right corner of the box around a part of a plot.
    limits(plot, x) = (box = WgpuMakie.data_limits(plot, x); (minimum(box)[Vec(1, 2)]..., maximum(box)[Vec(1, 2)]...))
    is_empty(box) = !all(isfinite, widths(box))

    @testset "The limits of a part of a plot" begin
        fig = Figure()
        ax = Axis(fig[1, 1])
        ## A line counts up to the places where it leaves the part, also between two of its points.
        line = scatterlines!(ax, [0, 10, 20, 30, 40], [0, 100, 0, NaN, 1000])
        @test limits(line, 5 .. 12) == (5, 50, 12, 100)
        @test limits(line, 2 .. 3) == (2, 20, 3, 30)
        @test is_empty(WgpuMakie.data_limits(line, 25 .. 35))
        @test is_empty(WgpuMakie.data_limits(line, 50 .. 60))
        @test limits(scatter!(ax, 1:9, 1:9), 1.5 .. 4) == (2, 2, 4, 4)
        @test limits(band!(ax, [0, 10], [0, 0], [0, 10]), 5 .. 6) == (5, 0, 6, 6)
        ## On an axis with a scale, a line is straight on the screen.
        log = Axis(fig[1, 2]; xscale = log10, yscale = log10)
        @test all(limits(lines!(log, [1, 100], [1, 10_000]), -5 .. 10) .≈ (1, 1, 10, 100))
    end

    @testset "The limits of a part of $what with many points" for (what, plot!, xs) in [
            ("a line", lines!, range(0, 1; length = 100_000)), ("a line in no order", lines!, rand(Xoshiro(1), 100_000)),
            ("a line of several colors", (ax, x, y) -> lines!(ax, x, y; color = y), range(0, 1; length = 100_000)), ("a cloud", scatter!, rand(Xoshiro(1), 100_000)),
        ]
        ys = randn(Xoshiro(2), length(xs))
        ## The points at the ends of each part belong to the data, so that lines have no other limits than their points.
        parts = [minmax(xs[i], xs[k]) for (i, k) in ((1, 100_000), (2_000, 2_010), (30_000, 80_000))]
        fig = Figure()
        plot = plot!(Axis(fig[1, 1]), xs, ys)
        known = [limits(plot, left .. right) for (left, right) in parts]
        ## Once a picture shows the plot, the graphics card answers.
        Makie.colorbuffer(fig)
        for ((left, right), before) in zip(parts, known)
            inside = extrema(ys[i] for i in eachindex(xs) if left <= xs[i] <= right)
            found = limits(plot, left .. right)
            @test all(isapprox.(found, before; atol = 1.0e-5))
            @test found[2] <= inside[1] + 1.0e-5 && found[4] >= inside[2] - 1.0e-5
        end
        ## After a change, the answer is that of the new points.
        Makie.update!(plot, arg2 = ys .+ 100)
        @test all(isapprox.(limits(plot, parts[1][1] .. parts[1][2]), known[1] .+ (0, 100, 0, 100); atol = 1.0e-4))
    end

    @testset "`pick` finds the plot and its element" begin
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1])
        map = heatmap!(ax, 1:3, 1:2, [1 2; 3 4; 5 6])
        line = lines!(ax, [1, 2, 3], [1, 1, 1]; color = :black, linewidth = 8)
        points = scatter!(ax, [1, 2, 3], [2, 2, 2]; markersize = 30)
        Makie.colorbuffer(fig)
        @test Makie.pick(fig, place(ax, 3, 2)) == (points, 3)
        @test Makie.pick(fig, place(ax, 1.5, 1))[1] === line
        @test Makie.pick(fig, place(ax, 2, 1.3)) == (map, 2)
        @test Makie.pick(fig, Point2f(-20, -20)) == (nothing, 0)
        ## Beside a marker, the closest plot is what lies there, and the marker comes after it.
        near = place(ax, 2, 2) .+ (0, 20)
        @test Makie.pick(fig, near, 10) == (map, 5)
        @test first.(Makie.pick_sorted(fig.scene, near, 10)) == [map, points]
        points.visible = false
        @test Makie.pick(fig, place(ax, 3, 2)) == (map, 6)
        ## Markers with a color each have another shader.
        colored = scatter!(ax, [1, 2, 3], [2, 2, 2]; markersize = 30, color = [:red, :green, :blue])
        @test Makie.pick(fig, place(ax, 3, 2)) == (colored, 3)
    end

    @testset "`pick` finds voxels and the places of a mesh" begin
        fig = Figure(size = (100, 100))
        scene = Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = campixel!)
        cells = voxels!(scene, 0 .. 50, 0 .. 100, 0 .. 100, ones(UInt8, 1, 2, 1); color = [:red])
        meshes = meshscatter!(scene, [Point3f(75, 25, 0), Point3f(75, 75, 0)]; markersize = 10)
        Makie.colorbuffer(fig)
        @test Makie.pick(fig, Point2f(25, 75)) == (cells, 2)
        @test Makie.pick(fig, Point2f(75, 75)) == (meshes, 2)
    end

    @testset "`pick` finds a marker `FastPixel()` in a plot of many" begin
        ## So many markers that a computation draws them, most of them at one place.
        many(points, others) = [fill(points, 250_000); others]
        fig = Figure(size = (100, 100))
        scene = Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = campixel!)
        linesegments!(scene, [0, 100], [50, 50]; linewidth = 4)
        markers = scatter!(scene, many(Point2f(10), Point2f[(30, 50), (50, 50), (50, 50), (70, 50)]); marker = Makie.FastPixel(), markersize = 2)
        above = linesegments!(scene, [70, 70], [0, 100]; linewidth = 4)
        Makie.colorbuffer(fig)
        @test Makie.pick(fig, Point2f(30, 50)) == (markers, 250_001)
        @test Makie.pick(fig, Point2f(50, 50)) == (markers, 250_003)
        @test Makie.pick(fig, Point2f(70, 50))[1] === above
        @test Makie.pick(fig, Point2f(50, 80)) == (nothing, 0)

        ## In 3D, with a marker near the camera that is too large for the computation, and a mesh in front of another marker.
        fig = Figure(size = (200, 200))
        ax = LScene(fig[1, 1]; show_axis = false)
        points = Point3f[(-1, 0, 0), (0.5, 4, 0), (1, 0, 0)]
        markers = scatter!(ax, many(Point3f(0, 0, 1), points); marker = Makie.FastPixel(), markersize = 0.1, markerspace = :data)
        wall = mesh!(ax, Rect3f(Vec3f(0.7, 1, -0.2), Vec3f(0.3, 0.1, 0.4)))
        cam3d!(ax.scene; eyeposition = Vec3f(0, 6, 0), lookat = Vec3f(0), upvector = Vec3f(0, 0, 1))
        Makie.colorbuffer(fig)
        at(point) = Makie.shift_project(ax.scene, Point3d(point))
        @test Makie.pick(fig, at(points[1])) == (markers, 250_001)
        @test Makie.pick(fig, at(points[2])) == (markers, 250_002)
        @test Makie.pick(fig, at(points[3]))[1] === wall
    end

    @testset "pick finds the marker under the mouse, whatever its color comes from" begin
        for color in (:red, [:red, :blue, :lime], 1:3), marker in (:rect, :diamond, :circle)
            fig = Figure(size = (100, 100))
            scene = Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = campixel!)
            markers = scatter!(scene, [20, 50, 80], [50, 50, 50]; color, marker, markersize = 20)
            Makie.colorbuffer(fig)
            @test Makie.pick(fig, Point2f(50, 50)) == (markers, 2)
            @test Makie.pick(fig, Point2f(35, 50)) == (nothing, 0)
        end
    end

    @testset "A window shows the figure and its changes" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        y = Observable([1.0, 3, 2])
        plot = scatter!(ax, 1:3, y; markersize = 20)
        screen = display(fig)
        @test screen isa Screen && isopen(screen)
        @test eventually(() -> screen.window.is_drawn)
        @test events(fig).window_open[]
        @test Makie.getscreen(fig.scene) === screen

        @testset "the wheel zooms the axis under the pointer" begin
            before = widths(ax.finallimits[])
            hover!(screen, ax, 2, 2)
            user!(screen, Desktop.Scrolled(0, 1, :wheel))
            @test eventually(() -> all(widths(ax.finallimits[]) .< before))
            ## A picture of the window shows what the user zoomed to.
            zoomed = ax.finallimits[]
            Makie.colorbuffer(screen)
            @test ax.finallimits[] == zoomed
        end

        @testset "two fingers on a touchpad zoom too, and tell how they move" begin
            before, fingers = widths(ax.finallimits[]), []
            watch = on(_ -> push!(fingers, screen.services.fingers()), events(fig).scroll; priority = 100)
            user!(screen, Desktop.Scrolled(0, 20, :started), Desktop.Scrolled(0, 20, :ended))
            @test eventually(() -> length(fingers) == 2 && all(widths(ax.finallimits[]) .< before))
            @test fingers == [(; phase, points = 20.0) for phase in (:started, :ended)]
            off(watch)
        end

        @testset "a window shows several changes at once" begin
            shown = Ref(0)
            watch = on(_ -> shown[] += 1, screen.services.updated)
            screen.services.update_once() do
                for size in (25, 30, 20)
                    plot.markersize = size
                    sleep(0.05)
                end
            end
            @test eventually(() -> shown[] == 1)
            off(watch)
        end

        @testset "buttons, keys and text reach Makie" begin
            key(action) = Desktop.KeyPressed(Int(Keyboard.a), action)
            user!(screen, Desktop.Entered(true), key(1), Desktop.Typed('a'))
            @test eventually(() -> Keyboard.a in events(fig).keyboardstate && events(fig).unicode_input[] == 'a')
            user!(screen, key(0), Desktop.ButtonPressed(Int(Mouse.right), true))
            @test eventually(() -> isempty(events(fig).keyboardstate) && Mouse.right in events(fig).mousebuttonstate)
            user!(screen, Desktop.ButtonPressed(Int(Mouse.right), false))
            @test eventually(() -> isempty(events(fig).mousebuttonstate))
        end

        @testset "the figure takes the size of the window, and the window that of the figure" begin
            resize!(screen.window, 500, 400)
            @test eventually(() -> size(fig.scene) == size(screen) != (300, 200))
            resize!(fig, 320, 240)
            scale = screen.window.scale
            @test eventually(() -> size(screen.window) == round.(Int, (320, 240) .* scale))
        end

        if Desktop.WINDOWS_HAVE_THREAD
            @testset "the window draws at a new size while Julia computes" begin
                shown() = size(Desktop.look_up!(screen.window))
                before = shown()
                ## A computation that lets no task run. It ends when the window has drawn, or after 20 s.
                compute() = (start = time(); while !(shown() != before && screen.window.is_drawn) && time() - start < 20 end)
                resize!(screen.window, 360, 280)
                compute()
                @test shown() != before && screen.window.is_drawn
                @test eventually(() -> size(fig.scene) == round.(Int, shown() ./ screen.window.scale))
            end
        end

        @testset "a picture of the figure shows its changes" begin
            plot.color = :red
            y[] = [3.0, 1, 2]
            autolimits!(ax)
            seen = Makie.colorbuffer(fig; px_per_unit = 1)
            at = round.(Int, place(ax, 1, 3))
            @test is_red(seen[size(seen, 1) - at[2], at[1]])
        end

        ## Wayland doesn't let a program place its windows.
        if !(Sys.islinux() && Desktop.on_wayland())
            @testset "the window draws nothing while another one covers it" begin
                ## Whether the viewer has not looked at a change of the plot yet.
                waits() = screen.description.plots[objectid(plot)].changed
                Desktop.place!(screen.window, 100, 100)
                cover = Desktop.Window("WgpuMakie test", 700, 600)
                ## The corners of a window are round on macOS, so the cover has to reach past those of the window below.
                Desktop.place!(cover, 60, 60)
                @test eventually(() -> !screen.window.seen)
                sleep(0.2)
                plot.color = :blue
                sleep(0.5)
                @test waits()
                close(cover)
                @test eventually(() -> screen.window.seen && !waits())
            end
        end

        @testset "the window rests until something changes" begin
            waits() = screen.description.plots[objectid(plot)].changed
            rested() = eventually(() -> screen.window.rests && screen.window.is_drawn)
            @test rested()
            ## The figure has no textures now. `pick` and a picture make them again, so the window has to rest once more.
            @test Makie.pick(fig, place(ax, 1, 3))[1] === plot
            @test !screen.window.rests
            @test rested()
            @test Makie.colorbuffer(fig) == Makie.colorbuffer(fig)
            @test !screen.window.rests
            @test rested()
            plot.color = :green
            @test !screen.window.rests
            @test eventually(() -> !waits() && screen.window.is_drawn)
            ## No plot tells about the color behind them.
            @test rested()
            color = fig.scene.backgroundcolor[]
            fig.scene.backgroundcolor[] = RGBAf(0, 1, 0, 1)
            @test !screen.window.rests
            fig.scene.backgroundcolor[] = color
            ## Another thread changes the plot after the last look at the figure, just before the window rests.
            @test rested()
            @lock WgpuMakie.FIGURE_LOCK begin
                Desktop.end_rest!(screen.window)
                fetch(Threads.@spawn plot.color = :purple)
                WgpuMakie.start_rest!(screen)
                @test !screen.window.rests
            end
            @test eventually(() -> !waits())
            ## The end of a rest is no step of an animation.
            @test rested()
            steps = Float64[]
            listener = on(tick -> push!(steps, tick.delta_time), events(fig).tick)
            plot.color = :red
            @test eventually(() -> length(steps) > 5)
            @test maximum(steps) < 0.5
            off(listener)
            ## An animation gets each frame of the screen.
            listener = on(tick -> nothing, events(fig).tick)
            sleep(1.5)
            @test !screen.window.rests
            off(listener)
            @test rested()
        end

        @testset "the library plays a transition while Julia computes" begin
            ax, color = first(contents(fig[1, 1])), plot.color[]
            limits = ax.finallimits[]
            result = WgpuMakie.play!(fig; duration = 1.5) do
                limits!(ax, 0, 20, 0, 20)
                :changed
            end
            @test result === :changed && ax.finallimits[].widths[1] ≈ 20
            ## The first frames may need new shaders.
            start = screen.window.frames
            @test eventually(() -> screen.window.frames >= start + 3)
            start = (Desktop.look_up!(screen.window); screen.window.frames)
            ## Garbage, and no pause in which another task of Julia could run.
            ends, kept = time() + 0.5, Any[]
            while time() < ends
                length(kept) > 100_000 ? empty!(kept) : push!(kept, rand(10))
            end
            Desktop.look_up!(screen.window)
            @test screen.window.frames > start + 5
            @test eventually(() -> screen.window.is_drawn) && !screen.window.has_failed
            ## Another one begins before the end of the first.
            WgpuMakie.play!(() -> limits!(ax, 0, 5, 0, 5), fig; duration = 0.5)
            sleep(0.2)
            WgpuMakie.play!(() -> limits!(ax, limits), fig; duration = 0.2)
            @test eventually(() -> screen.window.is_drawn && screen.window.rests) && !screen.window.has_failed
        end

        @testset "the window plays a timeline of Grafico" begin
            line(y) = Grafico.data((; x = 1:4, y)) * Grafico.mapping(:x, :y) * Grafico.visual(Lines)
            changing = Figure(line([1, 2, 3, 4]); size = (300, 200))
            own = display(WgpuMakie.Screen(), changing)
            @test eventually(() -> own.window.is_drawn)
            timeline = Grafico.plan(Grafico.to(changing => line([4, 3, 2, 1]); duration = 1))
            start = own.window.frames
            display(timeline)
            ## The library plays the change, so Makie's figure is the new one from the start.
            @test eventually(() -> 0 < timeline.time[] < 1)
            drawn = only(filter(plot -> plot isa Lines, first(filter(block -> block isa Axis, changing.content)).scene.plots))
            @test drawn[1][] == Point2d[(1, 4), (2, 3), (3, 2), (4, 1)]
            @test own.plays_until > time()
            @test eventually(() -> timeline.time[] == 1 && (Desktop.look_up!(own.window); own.window.is_drawn))
            @test own.window.frames > start + 5 && !own.window.has_failed
            ## If the user stops the timeline, the window shows the figure of that time at once.
            slower = Grafico.plan(Grafico.to(changing => line([1, 2, 3, 4]); duration = 60))
            display(slower)
            @test eventually(() -> slower.time[] > 0 && own.plays_until > time() + 30)
            Grafico.seek!(slower, 30)
            @test eventually(() -> (Desktop.look_up!(own.window); own.window.is_drawn && own.window.rests)) && own.plays_until > time()
            ends = own.plays_until
            ## From between two plots, Julia plays it on.
            display(slower)
            @test eventually(() -> slower.time[] > 30)
            @test own.plays_until == ends && !own.window.has_failed
            Grafico.seek!(slower, 60)
            close(own)
        end

        @testset "the next figure takes the window" begin
            window = screen.window
            next = display(Figure(size = (200, 200)))
            @test next === screen && next.window === window
            @test eventually(() -> next.window.is_drawn)
            sleep(1.5)
            start = next.window.frames
            display(Figure(size = (200, 200)); transition = 1.5)
            @test next.window === window
            ## The library draws the transition by itself. Its first frames may need new shaders, which take a part of the time.
            @test eventually(() -> (Desktop.look_up!(window); window.is_drawn && window.frames > start + 3))
            @test !events(fig).window_open[]
            own = display(WgpuMakie.Screen(), fig)
            @test isopen(next) && own.window !== window
            Desktop.ask_to_close(own.window)
            wait(own)
            @test !isopen(own) && isopen(next)
            close(next)
            @test eventually(() -> isempty(WgpuMakie.SCREENS))
        end
    end

    @testset "A tick tells whether the figure got a new frame" begin
        fig = Figure(size = (300, 200))
        points = Observable([Point2f(1, 1), Point2f(2, 2)])
        scatter!(Axis(fig[1, 1]; limits = (0, 3, 0, 3)), points)
        states, moves = Makie.TickState[], Ref(true)
        on(events(fig).tick) do tick
            push!(states, tick.state)
            moves[] && (points[] = [Point2f(1, 1), Point2f(2, 1 + length(states) % 2)])
        end
        screen = display(WgpuMakie.Screen(identity), fig)
        ## The browser draws each message at once.
        last_are(state) = (WgpuMakie.confirm!(screen, 1_000_000); length(states) > 10 && all(==(state), states[(end - 5):end]))
        @test eventually(() -> last_are(Makie.RegularRenderTick))
        moves[] = false
        @test eventually(() -> last_are(Makie.SkippedRenderTick))
        close(screen)
    end

    @testset "A browser gets the figure and its changes, one after the other" begin
        fig = Figure(size = (300, 200))
        color = Observable(:red)
        scatter!(Axis(fig[1, 1]), 1:3; color)
        messages = Vector{UInt8}[]
        screen = display(WgpuMakie.Screen(bytes -> push!(messages, bytes)), fig)
        @test length(messages) == 1
        ## The browser has 2 pixels for each point.
        WgpuMakie.receive!(screen, reinterpret(UInt8, [0.0, 0, 2, 0, 1, 0, 800, 600]))
        color[] = :blue
        sleep(0.2)
        @test length(messages) == 1 && size(fig.scene) == (300, 200)
        WgpuMakie.confirm!(screen, 1)
        @test eventually(() -> length(messages) == 2 && size(fig.scene) == (400, 300))
        @test size(Makie.colorbuffer(screen)) == (600, 800) && length(messages) == 2
        close(screen)
        @test eventually(() -> isempty(WgpuMakie.SCREENS))
    end

    @testset "A browser gets the changes while the main thread computes" begin
        color = Observable(:red)
        sent = Threads.Atomic{Int}(0)
        fig = scatter(1:3; color).figure
        ## A server shows figures from its own tasks, on other threads than the REPL.
        screen = fetch(Threads.@spawn display(WgpuMakie.Screen(_ -> Threads.atomic_add!(sent, 1)), fig))
        WgpuMakie.confirm!(screen, 1)
        color[] = :blue
        ## A computation that never lets another task run.
        start = time()
        while sent[] < 2 && time() - start < 10
            GC.safepoint()
        end
        @test sent[] == 2
        close(screen)
    end

    @testset "A browser far away gets the next changes early" begin
        color = Observable(:red)
        arrived = Channel{Float64}(Inf)
        screen = display(WgpuMakie.Screen(bytes -> Base.put!(arrived, time())), scatter(1:3; color))
        ## The connection delays each message and its confirmation by 0.3 s together.
        browser = Threads.@spawn for (i, sent) in enumerate(arrived)
            sleep(max(sent + 0.3 - time(), 0.001))
            WgpuMakie.confirm!(screen, i)
        end
        most, start = 0, time()
        while time() - start < 3
            color[] = color[] === :red ? :blue : :red
            sleep(0.02)
            most = max(most, length(screen.window.under_way))
        end
        @test most > 4
        close(screen)
        close(arrived)
        wait(browser)
    end

    # Send messages to a browser for 10 seconds of a clock that only this function moves, so a busy computer changes nothing. The browser draws
    # one message after the other, each in `duration(sent, is_alone)` seconds. The result is how many were under way at most after 5 s.
    function most_under_way(duration)
        window = WgpuMakie.WebWindow(identity, 300, 200)
        most, drawn = 0, Float64[]
        for now in 0:(1 / WgpuMakie.WEB_RATE):10
            while window.drawn < window.sent && drawn[window.drawn + 1] <= now
                WgpuMakie.confirm!(window, window.drawn + 1; now = drawn[window.drawn + 1])
            end
            if length(window.under_way) < window.allowed
                is_alone = isempty(window.under_way)
                push!(window.under_way, (now, is_alone))
                window.sent += 1
                push!(drawn, max(now, isempty(drawn) ? 0.0 : drawn[end]) + duration(now, is_alone))
            end
            now > 5 && (most = max(most, length(window.under_way)))
        end
        return most
    end

    @testset "A slow browser waits for few messages" begin
        @test most_under_way((sent, is_alone) -> 0.1) <= 3
        ## Also after it was slower for a moment.
        @test most_under_way((sent, is_alone) -> 3 < sent < 4 && is_alone ? 0.4 : 0.1) <= 3
    end

    @testset "A browser whose connection fails closes, and the others go on" begin
        color = Observable(:red)
        connected = Ref(true)
        messages = Vector{UInt8}[]
        lost, other = map((_ -> connected[] || error("The connection is gone"), bytes -> push!(messages, bytes))) do send
            display(WgpuMakie.Screen(send), scatter(1:3; color))
        end
        connected[] = false
        color[] = :blue
        WgpuMakie.confirm!(lost, 1)
        @test eventually(() -> !isopen(lost))
        WgpuMakie.confirm!(other, 1)
        @test eventually(() -> length(messages) == 2) && isopen(other)
        close(other)
    end

    # A viewer outside of the windows, as in a browser: a function that takes the messages, and one that gives the picture at any time of the
    # viewer's own clock.
    function viewer_of(width, height)
        picture = Desktop.Picture(Desktop.device(), width, height)
        figure = Desktop.Figure(Desktop.device(), picture)
        function read!(bytes)
            ## The messages, and then the arrays, each after its number and its length. Without messages, the viewer starts anew.
            length(bytes) == 4 && return figure = Desktop.Figure(Desktop.device(), picture)
            last = at = 4 + reinterpret(UInt32, bytes[1:4])[1]
            arrays = Dict{UInt32, Vector{UInt8}}()
            while at < length(bytes)
                number, count = reinterpret(UInt32, bytes[(at + 1):(at + 8)])
                arrays[number] = bytes[(at + 9):(at + 8 + count)]
                at += 8 + count
            end
            Desktop.tell!(figure, bytes[1:last], arrays)
        end
        look(time) = (Desktop.draw_now!(figure, picture, Float64(time), 1); copy(Desktop.pixels(picture)))
        return read!, look
    end
    line_at(y; axes = 1) = (fig = Figure(size = (300, 200)); foreach(i -> hlines!(Axis(fig[1, i]; limits = (0, 1, 0, 10)), y; linewidth = 5), 1:axes); fig)
    function alone(fig)
        read!, look = viewer_of(size(fig.scene)...)
        screen = display(WgpuMakie.Screen(read!; transition = 0), fig)
        seen = look(0)
        close(screen)
        return seen
    end

    @testset "A screen turns a figure into the next one if the user asked for transitions" begin
        read!, look = viewer_of(300, 200)
        screen = display(WgpuMakie.Screen(read!; transition = 0.1), line_at(2))
        old, new = look(0), alone(line_at(8))
        sleep(0.15)
        next = line_at(8)
        display(screen, next)
        look(1)
        look(1)
        halfway = look(1.05)
        @test halfway != old && halfway != new
        @test look(1.2) == new
        @test screen.figure === next && Makie.colorbuffer(screen; px_per_unit = 1) == Makie.colorbuffer(line_at(8); px_per_unit = 1)
        close(screen)
    end

    @testset "A transition runs at the speed of a video, $when" for (when, shows) in [("without a window", false), ("while a window shows the figure", true)]
        fig = Figure(size = (100, 100))
        scene = Scene(fig.scene; camera = campixel!)
        dot = scatter!(scene, [Point2f(20, 50)]; color = :red, marker = :rect, markersize = 10)
        screen = shows ? display(Screen(), fig) : nothing
        video = VideoStream(fig; framerate = 10, px_per_unit = 1)
        function place_in_frame()
            row = Makie.colorbuffer(video.screen, Makie.GLNative)[:, 50]
            recordframe!(video)
            return sum(findall(is_red, row)) / count(is_red, row) - 0.5
        end
        @test place_in_frame() ≈ 20 atol = 1
        WgpuMakie.play!(() -> dot[1] = [Point2f(80, 50)], fig; duration = 0.3)
        ## However long a frame takes.
        sleep(0.4)
        @test [place_in_frame() for _ in 1:5] ≈ [20, 40, 60, 80, 80] atol = 2
        ## Another video of the same figure starts at 0 again.
        video = VideoStream(fig; framerate = 10, px_per_unit = 1)
        WgpuMakie.play!(() -> dot[1] = [Point2f(20, 50)], fig; duration = 0.2)
        @test [place_in_frame() for _ in 1:3] ≈ [80, 50, 20] atol = 2
        shows && close(screen)
    end

    @testset "Two transitions that start one after the other play together in a video" begin
        fig = Figure(size = (100, 100))
        scene = Scene(fig.scene; camera = campixel!)
        low, high = (scatter!(scene, [Point2f(20, y)]; color = :red, marker = :rect, markersize = 10) for y in (25, 75))
        video = VideoStream(fig; framerate = 10, px_per_unit = 1)
        function places_in_frame()
            picture = Makie.colorbuffer(video.screen, Makie.GLNative)
            recordframe!(video)
            return [(row = picture[:, y]; sum(findall(is_red, row)) / count(is_red, row) - 0.5) for y in (25, 75)]
        end
        recordframe!(video)
        WgpuMakie.play!(() -> low[1] = [Point2f(80, 25)], fig; duration = 0.3)
        WgpuMakie.play!(() -> high[1] = [Point2f(80, 75)], fig; duration = 0.2)
        @test [places_in_frame() for _ in 1:5] ≈ [[20, 20], [40, 50], [60, 80], [80, 80], [80, 80]] atol = 2

        ## What changes after `play!` shows at once, even if no frame came between the two.
        WgpuMakie.play!(() -> low[1] = [Point2f(20, 25)], fig; duration = 0.3)
        high[1] = [Point2f(50, 75)]
        @test [places_in_frame() for _ in 1:2] ≈ [[80, 50], [60, 50]] atol = 2
    end

    @testset "The ticks of an axis move with its limits in a video" begin
        axis_figure(limits) = (fig = Figure(size = (300, 200)); (fig, Axis(fig[1, 1]; limits = (limits..., 0, 1), xticks = [-5, 0, 5, 10])))
        fig, ax = axis_figure((0, 10))
        video = VideoStream(fig; framerate = 10, px_per_unit = 1)
        WgpuMakie.play!(() -> xlims!(ax, -5, 5), fig; duration = 1)
        foreach(_ -> recordframe!(video), 1:5)
        halfway = Makie.colorbuffer(video.screen, Makie.GLNative)
        expected = Makie.colorbuffer(first(axis_figure((-2.5, 7.5))), Makie.GLNative; px_per_unit = 1)
        ## The places of the letters can differ by a fraction of a pixel.
        @test count(((a, b),) -> abs(Float64(Makie.red(a)) - Float64(Makie.red(b))) > 0.3, zip(halfway, expected)) < 20
    end

    @testset "A plot that was invisible during a transition shows later" begin
        fig = Figure(size = (100, 100))
        dot = scatter!(Scene(fig.scene; camera = campixel!), [Point2f(50, 50)]; color = :red, marker = :rect, markersize = 10, visible = false)
        video = VideoStream(fig; framerate = 10, px_per_unit = 1)
        WgpuMakie.play!(() -> nothing, fig; duration = 0.1)
        foreach(_ -> recordframe!(video), 1:4)
        dot.visible = true
        @test is_red(Makie.colorbuffer(video.screen, Makie.GLNative)[50, 50])
    end

    @testset "The next figure shows at once $when" for (when, transition, wait, axes, less_motion) in [
            ("by default", nothing, 0.15, 1, 0), ("while the user goes through many", 60, 0.15, 1, 0),
            ("if it has other axes", 0.1, 0.15, 2, 0), ("in a browser whose user wants less motion", 0.1, 0.15, 1, 1),
        ]
        read!, look = viewer_of(300, 200)
        settings = isnothing(transition) ? (;) : (; transition)
        screen = display(WgpuMakie.Screen(read!; settings...), line_at(2))
        WgpuMakie.receive!(screen, reinterpret(UInt8, [0.0, 0, 1, less_motion]))
        look(0)
        sleep(wait)
        display(screen, line_at(8; axes))
        @test look(1) == alone(line_at(8; axes))
        close(screen)
    end

    @testset "A screen goes on with the next figure, and leaves the one before" begin
        messages = Vector{UInt8}[]
        first, second = Figure(size = (300, 200)), Figure(size = (300, 200))
        screen, other = WgpuMakie.Screen(bytes -> push!(messages, bytes)), WgpuMakie.Screen(identity)
        foreach(screen -> display(screen, first), (screen, other))
        ## The browser gives the figure 400 x 300 points, and the next one fills them too.
        WgpuMakie.receive!(screen, reinterpret(UInt8, [0.0, 0, 2, 0, 1, 0, 800, 600]))
        WgpuMakie.confirm!(screen, 1)
        @test eventually(() -> size(first.scene) == (400, 300))
        @test display(screen, second) === screen && size(second.scene) == (400, 300)
        @test Makie.getscreen(first.scene) === other && events(first).window_open[]
        close(other)
        @test isnothing(Makie.getscreen(first.scene)) && !events(first).window_open[]
        ## After its end, the screen opens again in the same browser.
        close(screen)
        count = length(messages)
        display(screen, first)
        @test isopen(screen) && length(messages) > count
        close(screen)
        @test eventually(() -> isempty(WgpuMakie.SCREENS))
    end

    @testset "`display` leaves the limits of the user with `update = false`" begin
        fig = scatter(1:3)
        fig.axis.targetlimits[] = Rect2d(0, 0, 10, 10)
        screen = display(WgpuMakie.Screen(identity), fig; update = false)
        @test fig.axis.finallimits[] == Rect2d(0, 0, 10, 10)
        display(screen, fig)
        @test fig.axis.finallimits[] != Rect2d(0, 0, 10, 10)
        close(screen)
    end

    # The events of a browser: the pointer at `place` in the figure, and the left button going down or up.
    moved(fig, place) = [2.0, 0, place[1], size(fig.scene)[2] - place[2]]
    button(pressed) = [3.0, 0, pressed, 0]
    do!(screen, events...) = (WgpuMakie.receive!(screen, reinterpret(UInt8, reduce(vcat, events; init = Float64[]))); WgpuMakie.confirm!(screen, 1_000_000))
    middle(area) = minimum(area) .+ widths(area) ./ 2
    # Show the figure in a browser, and give the screen and a function that presses a button of the bar.
    function with_tools(use, fig; options...)
        screen = display(WgpuMakie.Screen(identity; options...), fig)
        try
            do!(screen, moved(fig, (100, 100)))
            @test eventually(() -> isnothing(screen.tools) || screen.tools.bar.visible[])
            use(screen, i -> do!(screen, moved(fig, middle(WgpuMakie.button_area(screen.tools, i))), button(1), button(0)))
        finally
            close(screen)
            @test eventually(() -> isempty(WgpuMakie.SCREENS))
        end
    end
    note(screen) = screen.tools.note.visible[] ? only(screen.tools.parts[:text].text[]) : ""

    @testset "The bar shows as soon as the pointer comes, before anything else changes" begin
        messages = Vector{UInt8}[]
        fig = scatter(1:3; figure = (; size = (300, 200))).figure
        screen = display(WgpuMakie.Screen(bytes -> push!(messages, bytes)), fig)
        @test eventually(() -> !isempty(messages))
        do!(screen)
        sleep(0.2)
        count = length(messages)
        do!(screen, moved(fig, (100, 100)))
        @test eventually(() -> length(messages) > count)
        close(screen)
        @test eventually(() -> isempty(WgpuMakie.SCREENS))
    end

    @testset "The bar comes with the pointer, and no picture has it" begin
        fig = scatter(1:3; figure = (; size = (300, 200))).figure
        without = Makie.colorbuffer(fig)
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools) && screen.tools.bar.visible[])
            @test Makie.colorbuffer(screen; px_per_unit = Makie.px_per_unit(screen)) == Makie.colorbuffer(fig; px_per_unit = Makie.px_per_unit(screen))
            do!(screen, moved(fig, middle(WgpuMakie.button_area(screen.tools, 2))))
            @test eventually(() -> note(screen) == "Drag to select points")
            do!(screen, [6.0, 0, 0, 0])
            @test eventually(() -> !screen.tools.bar.visible[])
        end
        with_tools(fig; toolbar = false) do screen, press
            @test eventually(() -> events(fig).mouseposition[] == (100, 100)) && isnothing(screen.tools)
        end
    end

    @testset "The tooltip says the values of the point under the pointer" begin
        fig = Figure(size = (600, 400))
        ax = Axis(fig[1, 1]; yscale = log10)
        points = scatter!(ax, [1, 2, 3], [1, 10, 1000]; label = "counts")
        named = lines!(ax, [1, 2, 3], [100, 200, 300]; inspector_label = (plot, index, value) -> "line at $index")
        heatmap!(Axis(fig[1, 2]), 1:2, 1:2, [1 2; 3 4])
        balls = meshscatter!(Axis3(fig[1, 3]), [Point3f(0), Point3f(1)]; markersize = 0.1, label = "balls")
        over(plot, i) = WgpuMakie.place_in_figure(plot, plot[1][][i])
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools))
            do!(screen, moved(fig, over(points, 2)))
            press(3)
            @test eventually(() -> screen.tools.tooltips)
            for (place, text) in (over(points, 2) => "counts\nx: 2\ny: 10", over(named, 3) => "line at 3", over(balls, 2) => "balls\nx: 1\ny: 1\nz: 1", (3, 3) => "")
                do!(screen, moved(fig, place))
                @test eventually(() -> note(screen) == text)
            end
            do!(screen, moved(fig, middle(viewport(content(fig[1, 2]).scene)[])))
            @test eventually(() -> startswith(note(screen), "heatmap\nx: 1.5\ny: 1.5"))
        end
    end

    @testset "A drag selects the points in a rectangle, and the axis doesn't zoom" begin
        fig = Figure(Grafico.data((; x = 1:4, y = 1:4)) * Grafico.mapping(:x, :y) * (Grafico.visual(Lines) + Grafico.visual(Scatter)); size = (400, 300))
        editor, ax = Grafico.editor(fig), only(filter(block -> block isa Axis, fig.content))
        place(x, y) = WgpuMakie.place_in_figure(ax.scene, Point2f(x, y))
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools))
            limits = ax.finallimits[]
            press(2)
            do!(screen, moved(fig, place(1.5, 1.5)), button(1), moved(fig, place(3.5, 3.5)))
            @test eventually(() -> screen.tools.parts[:area].visible[])
            do!(screen, button(0))
            @test eventually(() -> editor.brush_selection[] !== nothing)
            @test editor.brush_selection[].axis === ax && last.(editor.brush_selection[].plots) == [[2, 3], [2, 3]]
            @test eventually(() -> note(screen) == "2 points\nx: 2 to 3\ny: 2 to 3") && ax.finallimits[] == limits
            ## The rings stay on the points while the axis zooms.
            xlims!(ax, 2.5, 4)
            @test eventually(() -> length(screen.tools.parts[:rings][1][]) == 1 && screen.tools.parts[:rings][1][][1] ≈ place(3, 3))
            ## Escape ends it, and the next drag zooms.
            do!(screen, [4.0, Int(Keyboard.escape), 1, 0], [4.0, Int(Keyboard.escape), 0, 0])
            @test eventually(() -> isnothing(editor.brush_selection[]) && !screen.tools.parts[:area].visible[])
            do!(screen, moved(fig, place(2.6, 2)), button(1), moved(fig, place(3.5, 3)), button(0))
            @test eventually(() -> ax.finallimits[] != limits && widths(ax.finallimits[])[1] < 1.4)
        end
    end

    @testset "A program reads and sets the selection of a figure, in the units of the axis" begin
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1]; yscale = log10)
        lines!(ax, 1:4, [1, 10, 100, 1000])
        place(x, y) = WgpuMakie.place_in_figure(ax.scene, Point2f(x, y))
        selected = WgpuMakie.selection(fig)
        ## What is selected before the figure opens shows too.
        selected[] = (; axis = ax, limits = Rect2d(1.5, 5, 1, 95))
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools) && note(screen) == "1 point\nx: 2\ny: 10")
            press(2)
            do!(screen, moved(fig, place(2.5, 1.5)), button(1), moved(fig, place(3.5, 2.5)), button(0))
            @test eventually(() -> isapprox(selected[].limits, Rect2d(2.5, 10^1.5, 1, 10^2.5 - 10^1.5); atol = 0.001) && note(screen) == "1 point\nx: 3\ny: 100")
            ## A second window shows it too, although the pointer never was there.
            other = display(WgpuMakie.Screen(identity), fig)
            ## A browser gets the next message once it has drawn the one before.
            confirm() = foreach(shown -> WgpuMakie.confirm!(shown, 1_000_000), (screen, other))
            @test eventually(() -> (confirm(); !isnothing(other.tools)) && note(other) == note(screen))
            ## Between two points, the note says where the rectangle is.
            selected[] = (; axis = ax, limits = Rect2d(1.2, 1, 0.6, 9))
            @test eventually(() -> note(screen) == "x: 1.2 to 1.8\ny: 1 to 10")
            selected[] = nothing
            @test eventually(() -> (confirm(); !any(shown -> shown.tools.parts[:area].visible[], (screen, other))))
            close(other)
        end
    end

    @testset "A drag moves a legend, a plot and the border between two plots" begin
        fig = Figure(size = (800, 480))
        left, right = Axis(fig[1, 1]), Axis(fig[1, 2])
        points = scatter!(left, 1:3; label = "points")
        lines!(right, 1:3)
        legend = Legend(fig[1, 3], left)
        editor = Grafico.editor(fig)
        box(block) = block.layoutobservables.computedbbox[]
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools))
            drag(from, to) = do!(screen, moved(fig, from), button(1), moved(fig, (from .+ to) ./ 2), moved(fig, to), button(0))
            ## A click on the legend still hides its plot.
            entry = middle(box(legend))
            do!(screen, moved(fig, entry), button(1), button(0))
            @test eventually(() -> !points.visible[])
            do!(screen, button(1), button(0))
            @test eventually(() -> points.visible[])

            ## Until the user lets go, only outlines show where everything goes. Escape ends the drag.
            before = box(left)
            do!(screen, moved(fig, entry), button(1), moved(fig, middle(box(left))))
            @test eventually(() -> screen.tools.parts[:dragged].visible[] && !isempty(screen.tools.parts[:outlines][1][]))
            do!(screen, [4.0, Int(Keyboard.escape), 1, 0], button(0))
            @test eventually(() -> !screen.tools.parts[:dragged].visible[]) && box(left) == before

            drag(entry, middle(box(left)))
            @test eventually(() -> middle(box(legend)) in box(left))
            @test widths(box(left))[1] > widths(before)[1]

            divider = only(WgpuMakie.read_layout(screen).dividers)
            drag((divider.at, 240), (divider.at + 150, 240))
            @test eventually(() -> widths(box(left))[1] > 1.5 * widths(box(right))[1])
            @test abs(only(WgpuMakie.read_layout(screen).dividers).at - divider.at - 150) < 3

            grip = WgpuMakie.grip_box(WgpuMakie.read_layout(screen), only(filter(block -> block.id == objectid(left), WgpuMakie.read_layout(screen).blocks)))
            drag(middle(grip), middle(box(right)))
            @test eventually(() -> minimum(box(left))[1] > minimum(box(right))[1]) && isnothing(editor.error)
        end
    end

    @testset "The user adds text and shapes, moves them and writes in them" begin
        plain = Figure(size = (600, 400))
        lines!(Axis(plain[1, 1]), 0:6, sin)
        columns = (; x = [0:6; 0:6], y = [sin.(0:6); cos.(0:6)], name = repeat(["sin", "cos"]; inner = 7))
        plot = Grafico.@plot Grafico.data(columns) * Grafico.mapping(:x, :y; color = Grafico.binned(:name)) begin
            Grafico.visual(Lines)
        end
        of_plot = Figure(plot; size = (600, 400))
        key(key) = [4.0, Int(key), 1, 0, 4.0, Int(key), 0, 0]
        for (fig, codes) in [
                plain => [
                    """text!(ax, 2.0, 0.4; text = "Note")""", """annotation!(ax, 3.0, 0.5, 1.5, 0.8; labelspace = :data, style = Ann.Styles.LineArrow())""",
                    """annotation!(ax, 3.5, -0.3, 4.5, -0.9; text = "Note", labelspace = :data, style = Ann.Styles.LineArrow())""",
                    "vspan!(ax, 0.5, 1.0; color = (:gray50, 0.2))", "hspan!(ax, -0.7, -0.5; color = (:gray50, 0.2))",
                    "poly!(ax, Rect2d(5.0, 0.2, 0.5, 0.3); color = (:gray50, 0.2))", "hlines!(ax, 0.1)", "vlines!(ax, 5.8)",
                ],
                of_plot => [
                    """T(2, 0.4) * visual(Makie.Text, 0, 0; text = "Note")""", "visual(Arrows2D, [3], [0.5], [-1.5], [0.3])",
                    """T(3.5, -0.3) * (visual(Makie.Text, 0, 0; text = "Note") + visual(Arrows2D, [0], [0], [1], [-0.6]))""",
                ],
            ]
            axis() = first(filter(block -> block isa Axis, fig.content))
            place(x, y) = WgpuMakie.place_in_figure(axis().scene, Point2f(x, y))
            with_tools(fig) do screen, press
                drag(from, to) = do!(screen, moved(fig, from), button(1), moved(fig, to), button(0))
                known() = [mark["code"] for mark in WgpuMakie.added_marks(screen.tools)]
                function add(i, from, to)
                    press(4)
                    @test eventually(() -> screen.tools.menu_is_open)
                    do!(screen, moved(fig, middle(WgpuMakie.row_area(WgpuMakie.menu_area(screen.tools, screen), i))), button(1), button(0))
                    @test eventually(() -> !isnothing(screen.tools.adds))
                    drag(from, to)
                    @test eventually(() -> isnothing(screen.tools.adds))
                    do!(screen, key(Keyboard.enter))
                end
                @test eventually(() -> !isnothing(screen.tools))
                limits = axis().finallimits[]
                drags = [((2, 0.4), (2, 0.4)), ((3, 0.5), (1.5, 0.8)), ((3.5, -0.3), (4.5, -0.9)), ((0.5, 0), (1, 0.3)), ((3, -0.5), (4, -0.7)), ((5, 0.2), (5.5, 0.5)), ((3, 0.1), (3, 0.1)), ((5.8, 0), (5.8, 0))]
                for (i, code) in enumerate(codes)
                    add(i, place(drags[i][1]...), place(drags[i][2]...))
                    @test eventually(() -> length(known()) == i)
                    ## A pointer lies on a pixel, so the numbers differ a little.
                    numbers(code) = [parse(Float64, found.match) for found in eachmatch(r"-?\d+(\.\d+)?", code)]
                    words(code) = replace(code, r"-?\d+(\.\d+)?" => "")
                    @test words(known()[i]) == words(code)
                    @test numbers(known()[i]) ≈ numbers(code) atol = 0.05
                end
                @test axis().finallimits[] == limits

                ## A double click opens a text, and a drag moves it.
                click = (button(1), button(0))
                do!(screen, moved(fig, place(2, 0.4) .+ (12, 4)), click..., click...)
                @test eventually(() -> !isnothing(screen.tools.typing))
                do!(screen, (key(Keyboard.backspace) for _ in 1:4)..., ([5.0, Int(letter), 0, 0] for letter in "a \"b\" \$c")..., key(Keyboard.enter))
                @test eventually(() -> WgpuMakie.text_of(known()[1]) == "a \"b\" \$c")
                @test isempty(events(fig).keyboardstate)
                do!(screen, moved(fig, place(2, 0.4)), click..., click..., key(Keyboard.escape))
                @test eventually(() -> isnothing(screen.tools.typing))
                @test WgpuMakie.text_of(known()[1]) == "a \"b\" \$c"
                drag(place(2, 0.4), place(1, -0.5))
                handle() = only(handle for handle in WgpuMakie.read_handles(screen.tools, screen) if handle.mark == WgpuMakie.added_marks(screen.tools)[1]["id"])
                @test eventually(() -> all(abs.(handle().place .- place(1, -0.5)) .< 2))
                fig === plain && return

                ## In a figure from `@plot`, a text stays in the corner of the plot where the user puts it, also when the axis zooms.
                area = Rect2f(viewport(axis().scene)[])
                drag(place(1, -0.5), minimum(area) .+ (0.05, 0.95) .* widths(area))
                @test eventually(() -> startswith(known()[1], "T(relative(0.03), relative(0.97))"))
                ## An inset shows what the user drew larger. The user moves it, and its corner changes its size.
                add(9, place(2.8, -0.2), place(3.4, 0.3))
                bbox() = only(Grafico.editor(fig).state[]["insets"])["bbox"]
                @test eventually(() -> length(Grafico.editor(fig).state[]["insets"]) == 1) && bbox() == [0.56, 0.95, 0.56, 0.95]
                inset() = only(filter(block -> block.kind === :inset, WgpuMakie.read_layout(screen).blocks)).box
                before = inset()
                drag(middle(before), middle(before) .- (100, 60))
                @test eventually(() -> all(abs.(minimum(inset()) .- minimum(before) .+ (100, 60)) .<= 2))
                before = inset()
                drag(maximum(before), maximum(before) .- (40, 30))
                @test eventually(() -> all(abs.(widths(inset()) .- widths(before) .+ (40, 30)) .<= 2))
            end
        end
    end

    @testset "A text field takes accents, and characters that no font has" begin
        fig = Figure(size = (400, 100))
        box = Textbox(fig[1, 1]; width = 300)
        screen = display(WgpuMakie.Screen(; toolbar = false), fig)
        Makie.focus!(box)
        user!(screen, Desktop.Typed.(collect("é日b"))...)
        @test eventually(() -> box.displayed_string[] == "é日b")
        whole = Makie.colorbuffer(screen)
        user!(screen, Desktop.KeyPressed.(Int(Keyboard.backspace), (1, 0))...)
        @test eventually(() -> box.displayed_string[] == "é日")
        ## The figure still shows each change.
        @test Makie.colorbuffer(screen) != whole
        close(screen)
    end

    @testset "`fps = true` shows how many frames the window drew in the last second" begin
        fig = scatter(1:3; figure = (; size = (300, 200)))
        points, scene = fig.plot, Makie.get_scene(fig)
        for (options, is_shown) in ((; fps = true) => true, (; fps = true, toolbar = false) => true, (;) => false)
            with_tools(fig.figure; options...) do screen, press
                shown() = parse(Int, chopsuffix(only(screen.rate.label.text[]), " FPS"))
                @test is_shown ? eventually(() -> !isnothing(screen.rate) && !isempty(only(screen.rate.label.text[]))) : isnothing(screen.rate)
                is_shown || return
                ## A still figure needs no frame for the number.
                sleep(1.2)
                before = shown()
                sleep(0.3)
                @test shown() == before
                for size in 1:10
                    points.markersize = size
                    sleep(0.03)
                    do!(screen)
                end
                @test eventually(() -> 2 <= shown() <= 11)
                px = Makie.px_per_unit(screen)
                @test Makie.colorbuffer(screen; px_per_unit = px) == Makie.colorbuffer(fig; px_per_unit = px)
            end
        end
    end

    @testset "What the user adds is where the user puts it on any axis with numbers, and an axis with dates takes none" begin
        function add(screen, press, i, place)
            press(4)
            @test eventually(() -> screen.tools.menu_is_open)
            do!(screen, moved(screen.figure, middle(WgpuMakie.row_area(WgpuMakie.menu_area(screen.tools, screen), i))), button(1), button(0))
            @test eventually(() -> !isnothing(screen.tools.adds))
            do!(screen, moved(screen.figure, place), button(1), button(0), [4.0, Int(Keyboard.enter), 1, 0, 4.0, Int(Keyboard.enter), 0, 0])
        end
        added(screen) = [mark["code"] for mark in WgpuMakie.added_marks(screen.tools)]
        first_number(code) = parse(Float64, match(r"[(] ?(?:ax, )?([0-9.e]+)", code)[1])
        days = DateTime(2026, 1, 1):Day(1):DateTime(2026, 1, 10)
        columns = (; far = 1.0e7 .+ (0:9), low = 10.0 .^ (0:9), day = days, name = string.('a':'j'), y = 1:10)
        of_plot(x) = Figure(Grafico.@plot(Grafico.data(columns) * Grafico.mapping(x, :y), begin
            Grafico.visual(Lines)
        end); size = (600, 400))
        plain(x; settings...) = lines(x, 1:10; figure = (; size = (600, 400)), axis = (; settings...)).figure
        for fig in (plain(columns.far), plain(columns.low; xscale = log10), of_plot(:far), of_plot(Grafico.binned(:name)))
            with_tools(fig) do screen, press
                @test eventually(() -> !isnothing(screen.tools))
                axis = first(filter(block -> block isa Axis, fig.content))
                spot = Point2f(middle(viewport(axis.scene)[])) .- (100, 30)
                add(screen, press, 1, spot)
                @test eventually(() -> length(added(screen)) == 1)
                value = WgpuMakie.value_at(axis, spot)[1]
                a_pixel = abs(WgpuMakie.value_at(axis, spot .+ 1)[1] - value)
                @test first_number(added(screen)[1]) ≈ value atol = a_pixel / 5 rtol = 0
                ## The dot is there too, and a drag moves the text by as much as the pointer.
                handle() = only(WgpuMakie.read_handles(screen.tools, screen)).place
                @test handle() ≈ spot atol = 1
                do!(screen, moved(fig, spot), button(1), moved(fig, spot .+ (50, 40)), button(0))
                @test eventually(() -> isapprox(handle(), spot .+ (50, 40); atol = 1.5))
            end
        end
        fig = plain(collect(days))
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools))
            axis = first(filter(block -> block isa Axis, fig.content))
            press(4)
            @test eventually(() -> screen.tools.menu_is_open)
            do!(screen, moved(fig, middle(WgpuMakie.row_area(WgpuMakie.menu_area(screen.tools, screen), 1))), button(1), button(0))
            do!(screen, moved(fig, middle(viewport(axis.scene)[])), button(1), button(0))
            @test eventually(() -> note(screen) == "Text: not on an axis with dates or units")
            @test isempty(added(screen))
            do!(screen, [4.0, Int(Keyboard.escape), 1, 0, 4.0, Int(Keyboard.escape), 0, 0])
            ## A horizontal line has a place only on the axis with numbers.
            add(screen, press, 7, middle(viewport(axis.scene)[]))
            @test eventually(() -> length(added(screen)) == 1)
        end
        fig = of_plot(:day)
        with_tools(fig) do screen, press
            @test eventually(() -> !isnothing(screen.tools))
            axis = first(filter(block -> block isa Axis, fig.content))
            add(screen, press, 1, middle(viewport(axis.scene)[]))
            @test eventually(() -> startswith(note(screen), "The plot can't take this"))
            @test isempty(added(screen))
            do!(screen, button(1), button(0))
            @test eventually(() -> isempty(note(screen)))
        end
    end

    @testset "A click with Ctrl or Cmd shows an axis as at the start" begin
        fig = Figure(size = (600, 300))
        flat, deep = Axis(fig[1, 1]), Axis3(fig[1, 2]; azimuth = 0.3, elevation = 0.5)
        lines!(flat, 1:3)
        meshscatter!(deep, rand(Point3f, 5))
        center(axis) = middle(viewport(axis.scene)[])
        key(key, pressed) = [4.0, Int(key), pressed, 0]
        with_tools(fig) do screen, press
            view() = [deep.azimuth[], deep.elevation[], widths(deep.finallimits[])...]
            start, limits = view(), flat.finallimits[]
            for held in (Keyboard.left_control, Keyboard.left_super)
                do!(screen, moved(fig, center(deep)), button(1), moved(fig, center(deep) .+ 30), button(0), [9.0, 0, 0, 2])
                @test eventually(() -> !any(view() .≈ start))
                do!(screen, moved(fig, center(flat)), [9.0, 0, 0, 2])
                @test eventually(() -> flat.finallimits[] != limits)
                for axis in (deep, flat)
                    do!(screen, moved(fig, center(axis)), key(held, 1), button(1), button(0), key(held, 0))
                end
                @test eventually(() -> all(view() .≈ start) && flat.finallimits[] == limits)
                @test isempty(events(fig).keyboardstate)
            end
        end
    end

    @testset "A block goes where the pointer means" begin
        block(id, kind, box) = WgpuMakie.BlockBox(id, kind, Rect2f(box...), nothing, kind === :legend, true)
        ## Two plots, a legend at their right and a color bar below them.
        blocks = [block(1, :axis, (50, 150, 350, 400)), block(2, :axis, (450, 150, 350, 400)), block(3, :legend, (840, 310, 100, 80)), block(4, :colorbar, (50, 60, 750, 16))]
        layout = WgpuMakie.Layout(Vec2f(1000, 600), blocks, WgpuMakie.Divider[])
        function drop(id, pointer)
            place = WgpuMakie.place_of_drop(layout, blocks[id], Point2f(pointer), Rect2f(pointer, widths(blocks[id].box)))
            return isnothing(place) ? nothing : (place["at"], (place[name] for name in ("target_id", "side") if haskey(place, name))...)
        end
        for (id, pointer, place) in [
                (3, (200, 300), ("inside", 1)), (3, (820, 500), ("beside", 2, "right")), (3, (990, 300), ("edge", "right")), (3, (880, 350), nothing),
                (4, (200, 120), ("beside", 1, "bottom")), (4, (425, 120), ("beside_all", "bottom")), (4, (870, 320), ("beside", 3, "left")),
                (1, (625, 350), ("swap", 2)), (1, (625, 530), ("beside", 2, "top")), (1, (200, 300), nothing),
            ]
            @test drop(id, pointer) == place
        end
        ## The upper right corner of an inset follows the pointer, and stays in the plot.
        inset = WgpuMakie.BlockBox(5, :inset, Rect2f(100, 200, 100, 100), 1, false, true)
        grab = WgpuMakie.ResizeInset(inset, blocks[1], (true, true))
        @test WgpuMakie.grab_box(grab, Point2f(200, 300), Point2f(250, 900)) == Rect2f(100, 200, 150, 350)
    end

    @testset "A figure without a change needs no bytes, and a changed plot only its own" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        lines!(ax, 1:10_000, rand(10_000))
        points = scatter!(ax, 1:3, [0.5, 0.5, 0.5])
        description = Description()
        ## How many bytes the messages have, and how many the arrays.
        described() = length(describe!(description, fig)), sum(Desktop.count_bytes, values(description.new_arrays); init = 0)
        @test described()[2] > 80_000
        @test described() == (length(WgpuMakie.frame(empty!(WgpuMakie.Batch()))), 0)
        ## A new size of the figure moves the axis and its ticks, and the points stay.
        resize!(fig, 350, 220)
        @test described()[2] < 10_000
        points.color = :red
        messages, arrays = described()
        @test messages < 3_000 && arrays == 0
        delete!(ax, points)
        @test 0 < length(describe!(description, fig)) < 3_000
        WgpuMakie.forget!(description)
    end

    WgpuMakie.activate!()
end

# What a user gets from a figure: its picture, what is under the pointer, and how it follows edits and input. `runtests.jl` includes
# this file once for each viewer, which draws what `activate!` says. The parts of the test that differ between the viewers are the
# functions at the top.

# A plot evaluates its code again in `Main` when the editor changes it, so its functions live here.
line_fit(x, y) = (a = hcat(x, one.(x)) \ y; (; x, y = a[1] .* x .+ a[2]))

function count_non_white(img)
    return count(c -> (red(c) < 0.96 || green(c) < 0.96 || blue(c) < 0.96), img)
end

editor(screen) = Grafico.editor(screen.figure)
"Do what a button or a field of the plot editor does."
edit!(screen, command) = editor(screen)(command)
"What the plot editor shows about the figure of `screen`."
editor_state(screen) = editor(screen)(Dict("cmd" => "read_state"))

# Show a figure where the user can point, click, scroll and type, without a window. For the Julia viewer that is a page.
show_figure(figure; settings...) = show_figure(Val(VIEWER), figure; settings...)
show_figure(::Val{:rust}, figure; settings...) = display(WgpuMakie.Screen(; visible = false, settings...), figure)
show_figure(::Val{:julia}, figure; settings...) =
    WgpuMakie.display_in_client(identity, figure; size = size(figure.scene), viewer = :julia, settings...)

# Places are in the figure, from its lower left corner.
function point!(screen::WgpuMakie.Screen, place, kind = "move", buttons = 0; ctrl = false, more...)
    return WgpuMakie._handle_viewer_event!(screen, Dict{String, Any}("op" => "pointer_event", "kind" => kind, "x" => Float64(place[1]),
        "y" => Float64(place[2]), "buttons" => UInt8(buttons), "modifiers" => ctrl ? 0x02 : 0x00, (string(name) => value for (name, value) in more)...))
end
click!(screen::WgpuMakie.Screen, place; ctrl = false) =
    (point!(screen, place; ctrl); point!(screen, place, "down", 1; ctrl); point!(screen, place, "up"; ctrl))
scroll!(screen::WgpuMakie.Screen, place, steps; ctrl = false) = point!(screen, place, "scroll"; ctrl, scroll = collect(Float64, steps))
function key!(screen::WgpuMakie.Screen, key, pressed; text = nothing)
    name = key === Keyboard.left ? "Named(ArrowLeft)" : lowercase(string(Char(Int(key))))
    return WgpuMakie._handle_viewer_event!(screen, Dict{String, Any}("op" => "key_event", "key" => name, "pressed" => pressed,
        "modifiers" => 0x00, "text" => isnothing(text) ? nothing : string(text)))
end

# The page gives four numbers for each event: see `web/page.js`.
function user!(screen::WgpuMakie.JuliaScreen, events...)
    WgpuMakie.receive!(screen, reinterpret(UInt8, reduce(vcat, events)))
    @lock WgpuMakie.FIGURE_LOCK WgpuMakie.take_events!(screen)
    return
end
moved(screen, (x, y)) = [2.0, 0, x, size(screen.figure.scene)[2] - y]
pressed(key, action) = [4.0, Int(key), action, 0]
holding(events, ctrl) = ctrl ? [pressed(Keyboard.left_control, 1), events..., pressed(Keyboard.left_control, 0)] : events
click!(screen::WgpuMakie.JuliaScreen, place; ctrl = false) =
    user!(screen, moved(screen, place), holding([[3.0, 0, 1, 0], [3.0, 0, 0, 0]], ctrl)...)
scroll!(screen::WgpuMakie.JuliaScreen, place, steps; ctrl = false) = user!(screen, moved(screen, place), holding([[9.0, 0, steps...]], ctrl)...)
function key!(screen::WgpuMakie.JuliaScreen, key, is_pressed; text = nothing)
    is_repeated = is_pressed && key in events(screen.figure).keyboardstate
    user!(screen, pressed(key, is_repeated ? 2 : is_pressed ? 1 : 0))
    isnothing(text) || user!(screen, [5.0, Int(text), 0, 0])
    return
end
"Scroll over the middle of an axis, and return its limits."
scroll_over!(screen, axis, steps; ctrl = false) = (scroll!(screen, Makie.center(viewport(axis.scene)[]), steps; ctrl); axis.targetlimits[])

"How many scenes and plots the viewer keeps."
count_parts(screen::WgpuMakie.Screen) = (length(screen.id_to_scene), length(screen.id_to_plot))
count_parts(screen::WgpuMakie.JuliaScreen) = (length(screen.description.scenes), length(screen.description.plots))

window_of(screen::WgpuMakie.Screen) = screen.viewer
window_of(screen::WgpuMakie.JuliaScreen) = screen.window

@testset "Figures with the $VIEWER viewer" begin
    # The sizes below are in pixels, so one pixel for each unit of the figure.
    WgpuMakie.activate!(; viewer = VIEWER, visible = false, px_per_unit = 1)

    @testset "A figure can be shown in each format that it offers" begin
        fig = scatter(1:3)
        offered = filter(format -> showable(format, fig), ["image/png", "image/jpeg", "image/svg+xml", "application/pdf", "text/html"])
        @test "image/png" in offered
        for format in offered
            @test !isempty(sprint(show, MIME(format), fig))
        end
        @test_throws "saves figures as PNG" save(tempname() * ".svg", fig)
    end

    @testset "2D Axis + Lines + LineSegments + Scatter + Text + PNG save" begin
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1]; title = "2D Test", xlabel = "X", ylabel = "Y")
        lines!(ax, [0.0, 1.0, 2.0, 3.0], [0.5, 2.0, 1.0, 2.5]; color = :blue, linewidth = 4)
        linesegments!(ax, [Point2f(0.0, 0.0), Point2f(3.0, 0.0)]; color = :green, linewidth = 3)
        scatter!(ax, [0.5, 1.5, 2.5], [1.0, 2.2, 1.5]; color = :red, markersize = 16)
        text!(ax, 1.5, 2.6; text = "Hello WgpuMakie", color = :black)

        img = Makie.colorbuffer(fig)
        @test size(img) == (300, 400)
        @test count(c -> red(c) > 0.7 && green(c) < 0.3 && blue(c) < 0.3, img) > 40
        @test count(c -> blue(c) > 0.7 && red(c) < 0.3 && green(c) < 0.3, img) > 40
        @test count(c -> green(c) > 0.5 && red(c) < 0.3 && blue(c) < 0.3, img) > 20

        tmp_png = joinpath(tempdir(), "wgpu_makie_test_2d.png")
        isfile(tmp_png) && rm(tmp_png; force = true)
        Makie.save(tmp_png, fig)
        @test isfile(tmp_png)
        @test filesize(tmp_png) > 500
        rm(tmp_png; force = true)

        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    @testset "`save` writes a figure as a web page" begin
        page = tempname() * ".html"
        save(page, scatter(1:3); title = "Three points")
        @test startswith(read(page, String), "<!doctype html>")
        @test occursin("<title>Three points</title>", read(page, String))
    end

    @testset "One number as the color takes its color from the colormap" begin
        # At 0.5 the colormap is green, below its range `lowclip` holds, and NaN has its own color.
        colors = (; colormap = [:red, :lime, :blue], colorrange = (0, 1), lowclip = :magenta, nan_color = :yellow)
        plots = [
            (ax, color) -> lines!(ax, [0, 1], [0, 0]; color, linewidth = 40, colors...),
            (ax, color) -> linesegments!(ax, [0, 1], [0, 0]; color, linewidth = 40, colors...),
            (ax, color) -> scatter!(ax, [0.5], [0]; color, markersize = 60, marker = Rect, colors...),
            (ax, color) -> mesh!(ax, Rect2f(0, -1, 1, 2); color, shading = NoShading, colors...),
            (ax, color) -> meshscatter!(ax, [0.5], [0]; color, markersize = 0.3, shading = NoShading, colors...),
        ]
        for plot! in plots, (color, expected) in (0.5 => colorant"lime", -1 => colorant"magenta", NaN => colorant"yellow")
            fig = Figure(size = (100, 100))
            ax = Axis(fig[1, 1]; limits = (0, 1, -1, 1))
            hidedecorations!(ax)
            plot!(ax, color)
            @test RGB{Float32}(Makie.colorbuffer(fig)[50, 50]) ≈ RGB{Float32}(expected) atol = 0.02
            close(Makie.getscreen(fig.scene))
        end
    end

    @testset "A line of width 0 is invisible, as are the edges of a band without a stroke" begin
        for plot! in (ax -> lines!(ax, [0, 1], [0, 1]; color = :black, linewidth = 0), ax -> band!(ax, [0, 1], [0, 0], [1, 1]; color = :white))
            fig = Figure(size = (100, 100))
            ax = Axis(fig[1, 1])
            hidedecorations!(ax)
            hidespines!(ax)
            plot!(ax)
            @test count_non_white(Makie.colorbuffer(fig)) == 0
            close(Makie.getscreen(fig.scene))
        end
    end

    @testset "The marker `FastPixel()` is a square" begin
        fig = Figure(size = (200, 200))
        scatter!(Axis(fig[1, 1]), [Point2f(0, 0)]; marker = Makie.FastPixel(), markersize = 20, color = :red)
        @test 340 < count(c -> c.r > 0.8 && c.g < 0.2, Makie.colorbuffer(fig)) <= 400
        close(Makie.getscreen(fig.scene))
    end

    @testset "Heatmap and Image" begin
        fig = Figure(size = (400, 240))
        ax1 = Axis(fig[1, 1])
        mat = Float32[i + j for i in 1:20, j in 1:20]
        heatmap!(ax1, mat; colormap = :viridis)

        ax2 = Axis(fig[1, 2])
        rgba_img = [RGBAf(i / 20, 0.1f0, 1.0f0 - j / 20, 1.0f0) for i in 1:20, j in 1:20]
        image!(ax2, rgba_img)

        img = Makie.colorbuffer(fig)
        @test size(img) == (240, 400)
        @test count_non_white(img) > 5000

        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    @testset "The open list of a menu covers the blocks made after the menu" begin
        fig = Figure(size = (200, 200))
        menu = Menu(fig[1, 1]; options = ["one", "two", "three"], cell_color_inactive_even = :blue, cell_color_inactive_odd = :blue, cell_color_active = :blue)
        Box(fig[2, 1]; color = :red)
        rowsize!(fig.layout, 2, Relative(0.8))
        blues(img) = count(c -> blue(c) > 0.9 && red(c) < 0.1, img)
        closed = blues(Makie.colorbuffer(fig))
        menu.is_open = true
        @test blues(Makie.colorbuffer(fig)) > closed + 2000

        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    @testset "A plot keeps its place in the draw order after another scene gains plots" begin
        fig = Figure(size = (200, 200))
        before, after = Scene(fig.scene; camera = campixel!), Scene(fig.scene; camera = campixel!)
        background = poly!(after, Rect2f(50, 50, 100, 100); color = :blue)
        scatter!(after, Point2f(100, 100); color = :red, markersize = 40)
        Makie.colorbuffer(fig)
        ## The same screen draws both pictures, so the second one has only the plots that changed.
        screen = Makie.getscreen(fig.scene)
        reds() = count(c -> red(c) > 0.9 && blue(c) < 0.1, Makie.colorbuffer(screen))
        shown = reds()
        @test shown > 100
        foreach(x -> scatter!(before, Point2f(x, 10); color = :black), 10:20)
        Makie.colorbuffer(screen)
        background.color = :green
        Makie.colorbuffer(screen)
        ## The viewer sorts the plots again when one arrives.
        scatter!(after, Point2f(10, 10); color = :black, markersize = 1)
        Makie.colorbuffer(screen)
        @test reds() == shown
        close(screen)
    end

    @testset "A plot added to a drawn figure can get its inspector label later" begin
        fig, ax, _ = scatter(1:3, 1:3)
        Makie.colorbuffer(fig)
        screen = Makie.getscreen(fig.scene)
        plot = lines!(ax, 1:3, 3:-1:1)
        Makie.colorbuffer(screen)
        plot.inspector_label = (_, index, _) -> "Point $index"
        Makie.colorbuffer(screen)
        @test plot.inspector_label[](plot, 2, nothing) == "Point 2"
        close(screen)
    end

    @testset "3D Axis3 + Surface + Mesh + MeshScatter" begin
        fig = Figure(size = (360, 320))
        ax = Axis3(fig[1, 1])
        xs = range(-2, 2; length = 20)
        ys = range(-2, 2; length = 20)
        zs = [sin(x) * cos(y) for x in xs, y in ys]
        surface!(ax, xs, ys, zs; colormap = :plasma, shading = true)
        mesh!(ax, GeometryBasics.Sphere(Point3f(0, 0, 1.5), 0.4f0); color = :orange, shading = true)
        meshscatter!(ax, [Point3f(-1, -1, 1), Point3f(1, 1, 1)]; markersize = 0.25, color = :teal)

        img = Makie.colorbuffer(fig)
        @test size(img) == (320, 360)
        @test count_non_white(img) > 2000

        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    @testset "Live Observable update + GPU picking" begin
        pts = Observable(Point2f[(1.0, 5.0), (5.0, 5.0), (9.0, 5.0)])
        fig = Figure(size = (300, 300))
        ax = Axis(fig[1, 1]; limits = (0, 10, 0, 10))
        hidedecorations!(ax)
        hidespines!(ax)
        plt = scatter!(ax, pts; color = :red, markersize = 36)

        img1 = Makie.colorbuffer(fig)
        scr = Makie.getscreen(fig.scene)
        @test !isnothing(scr)

        # Pick middle point (5.0, 5.0) at center of canvas
        vp = Makie.viewport(ax.scene)[]
        mid_xy = (minimum(vp)[1] + widths(vp)[1] * 0.5, minimum(vp)[2] + widths(vp)[2] * 0.5)
        picked_plt, picked_idx = Makie.pick_closest(fig.scene, scr, mid_xy, 15)
        @test picked_plt === plt
        @test picked_idx == 2

        # Mutate observable -> move middle point up to (5.0, 8.5)
        pts[] = Point2f[(1.0, 5.0), (5.0, 8.5), (9.0, 5.0)]
        img2 = Makie.colorbuffer(fig; update = true)
        @test img1 != img2

        # Center should no longer hit index 2, upper point should hit index 2
        upper_xy = (minimum(vp)[1] + widths(vp)[1] * 0.5, minimum(vp)[2] + widths(vp)[2] * 0.85)
        picked_plt2, picked_idx2 = Makie.pick_closest(fig.scene, scr, upper_xy, 15)
        @test picked_plt2 === plt
        @test picked_idx2 == 2

        close(scr)
        @test !isopen(scr)
    end

    @testset "Grafico quickstart integration" begin
        rows = [(x = Float64(i), y = Float64(i)^1.5, grp = iseven(i) ? "even" : "odd") for i in 1:10]
        spec = @plot data(rows) * mapping(:x, :y; color = binned(:grp)) begin
            visual(Scatter; markersize = 12)
            visual(Lines; linewidth = 2)
        end
        fig = Figure(spec)
        img = Makie.colorbuffer(fig)
        @test size(img, 1) > 100 && size(img, 2) > 100
        @test count_non_white(img) > 500
        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    # In a transition, parts with the same name are the same thing.
    @testset "The groups of a Grafico plot keep their names when another group appears" begin
        table = (x = 1.0:6.0, y = [1.0, 3, 2, 5, 4, 6], group = ["odd", "even", "odd", "even", "odd", "even"])
        odd = (; (column => values[1:2:end] for (column, values) in pairs(table))...)
        "The number of markers under each name in the axis."
        function markers(table)
            fig = Figure(data(table) * mapping(:x, :y; color = binned(:group)) * visual(Scatter))
            names = WgpuMakie.part_names(fig)
            axis = only(block for block in fig.content if block isa Axis)
            return sort([names[objectid(plot)] => length(plot[1][]) for plot in axis.scene.plots])
        end
        @test markers(odd) == ["axis/plots/line 1/odd" => 3]
        @test markers(table) == ["axis/plots/line 1/even" => 3, "axis/plots/line 1/odd" => 3]
    end

    @testset "New settings and new input of a Grafico plot change its picture" begin
        rows1 = (x = Float64.(1:6), y = Float64.(1:6) .^ 2, grp = [iseven(i) ? "even" : "odd" for i in 1:6])
        rows2 = (x = Float64.(1:6), y = 10.0 .- Float64.(1:6), grp = rows1.grp)
        spec = @plot mapping(:x => "X val", :y => "Y val"; color = binned(:grp)) begin
            visual(Scatter; markersize = 10)
        end
        input = Observable{Any}(rows1)
        fig = Figure(spec, input)
        source = Grafico.graphic(fig)
        img1 = Makie.colorbuffer(fig)

        ax = first(c for c in fig.content if c isa Axis)
        leaf_scatter = nothing
        function find_scatter(p)
            p isa Scatter && (leaf_scatter = p; return)
            for child in p.plots
                find_scatter(child)
            end
        end
        foreach(find_scatter, ax.scene.plots)
        @test leaf_scatter !== nothing
        source[] = Grafico.set_visual(source[], 1, :markersize, 26)
        img2 = Makie.colorbuffer(fig; update = true)
        @test img1 != img2

        input[] = rows2
        img3 = Makie.colorbuffer(fig; update = true)
        @test img2 != img3
        @test all(s -> all(==(26), s.markersize[]), begin
            found = Scatter[]
            function collect_s(p)
                p isa Scatter && push!(found, p)
                foreach(collect_s, p.plots)
            end
            foreach(collect_s, ax.scene.plots)
            found
        end)

        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    @testset "Editor protocol & live bi-directional editing" begin
        rows = [(x = Float64(i), y = Float64(i)^1.5, grp = iseven(i) ? "even" : "odd") for i in 1:8]
        spec = @plot data(rows) * mapping(:x, :y; color = binned(:grp)) begin
            visual(Scatter; markersize = 8, color = :steelblue)
            Axes(x = (; scale = identity))
            Inspector(:color; title = "Editable")
        end
        fig = Figure(spec)
        img1 = Makie.colorbuffer(fig)
        scr = Makie.getscreen(fig.scene)
        @test !isnothing(scr)

        snap = editor_state(scr)
        @test snap["has_grafico"] == true
        @test snap["available_columns"] == ["grp", "x", "y"]
        @test startswith(snap["code"], "@plot data(")

        # An edit typed in the GUI changes the plot, whose code holds the value of the expression
        edit!(scr, Dict("cmd" => "set_visual", "layer_id" => 1, "key" => "markersize", "expr" => "6 * 4"))
        @test editor(scr).error === nothing
        @test occursin("markersize = 24", repr(Grafico.graphic(fig)[]))
        img2 = Makie.colorbuffer(fig; update = true)
        @test img1 != img2

        # Add, toggle visibility, reorder, and remove layer + coord, legend, theme, inspector
        edit!(scr, Dict("cmd" => "add_layer", "plottype_expr" => "Lines"))
        @test length(Grafico.graphic(fig)[].lines) == 2

        edit!(scr, Dict("cmd" => "move_layer", "layer_id" => 2, "delta" => -1))
        @test occursin(r"visual\(Lines\)\n.*visual\(Scatter", repr(Grafico.graphic(fig)[]))

        edit!(scr, Dict("cmd" => "set_coord", "key" => "xscale", "expr" => "log10"))
        ax = first(c for c in fig.content if c isa Axis)
        @test ax.xscale[] === log10

        edit!(scr, Dict("cmd" => "set_legend", "key" => "position", "expr" => ":bottom"))
        edit!(scr, Dict("cmd" => "set_theme", "base" => "dark", "key" => "fontsize", "expr" => "15"))
        edit!(scr, Dict("cmd" => "request_code", "include_imports" => true, "include_figure" => true))
        @test editor(scr).include_imports == true
        @test editor(scr).include_figure == true
        full_code = editor_state(scr)["code"]
        @test startswith(full_code, "using Makie, Grafico")
        @test occursin("fig = Figure(plot)", full_code)

        # Syntax error resilience: invalid expression records error without crashing or dropping plot
        edit!(scr, Dict("cmd" => "set_visual", "layer_id" => 1, "key" => "markersize", "expr" => "1 + * )"))
        @test editor(scr).error !== nothing

        # Valid edit clears error state; the Scatter line is now the second line
        edit!(scr, Dict("cmd" => "set_visual", "layer_id" => 2, "key" => "markersize", "expr" => "12"))
        @test editor(scr).error === nothing
        close(scr)

        # Plain Makie fallback editing (axes + plot attributes)
        pfig = Figure(size = (400, 300))
        pax = Axis(pfig[1, 1]; title = "Before", xlabel = "t")
        pplt = scatter!(pax, [1.0, 2.0, 3.0], [1.0, 4.0, 9.0]; markersize = 10, color = :steelblue)
        Grafico.editor(pfig)
        pimg1 = Makie.colorbuffer(pfig)
        pscr = Makie.getscreen(pfig.scene)
        @test editor_state(pscr)["has_grafico"] == false

        aid = UInt64(objectid(pax))
        pid = UInt64(objectid(pplt))
        edit!(pscr, Dict("cmd" => "set_axis_attr", "axis_id" => aid, "key" => "title", "expr" => "\"After\""))
        @test pax.title[] == "After"
        edit!(pscr, Dict("cmd" => "set_plot_attr", "plot_id" => pid, "key" => "markersize", "expr" => "28"))
        @test all(==(28), pplt.markersize[])
        pimg2 = Makie.colorbuffer(pfig; update = true)
        @test pimg1 != pimg2

        close(pscr)
    end

    @testset "A move along the timeline of the edits shows in the window and in the viewer's editor" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        dots = scatter!(ax, 1:3; color = :red)
        Makie.colorbuffer(fig)
        screen = Makie.getscreen(fig.scene)
        ## The figure gets its editor after its display.
        editor = Grafico.editor(fig)
        first_picture = Makie.colorbuffer(fig)
        edit!(screen, Dict("cmd" => "set_plot_attr", "plot_id" => objectid(dots), "key" => "color", "expr" => ":blue"))
        @test Makie.colorbuffer(fig) != first_picture
        Grafico.seek!(Grafico.timeline(fig), 0)
        @test Makie.colorbuffer(fig) == first_picture
        close(screen)
    end

    @testset "The panel of the plot editor shows a change from code at the next update of the window" begin
        fig = Figure(size = (300, 300))
        line = lines!(Axis(fig[1, 1]), 1:5; linewidth = 2)
        Makie.colorbuffer(fig)
        panel = Grafico.plot_editor(fig)
        picture() = copy(Makie.colorbuffer(panel.figure))
        first_picture = picture()
        @test count(c -> c.r > 0.5, first_picture) > 500
        line.linewidth = 7
        Makie.colorbuffer(fig)
        shows(text) = any(b -> hasproperty(b, :label) && b.label[] == text, Grafico.EditorPanel.blocks(panel))
        timedwait(() -> shows("7"), 5)
        @test shows("7")
        @test picture() != first_picture
        close(Makie.getscreen(panel.figure.scene))
        close(Makie.getscreen(fig.scene))
    end

    @testset "A scroll area moves its contents, and the pointer finds them there" begin
        ## The area is the lower part of the window, and nothing of its contents shows above it.
        window = Scene(size = (200, 130), camera = campixel!)
        area = Grafico.EditorPanel.ScrollArea(Scene(window; viewport = Observable(Rect2i(0, 0, 200, 100)), camera = campixel!))
        top = widths(area.scene.viewport[])[2]
        ## A red square, and a text field 100 points below it.
        poly!(area.scene, Rect2f(0, top - 50, 200, 50); color = :red)
        field = Grafico.EditorPanel.Field(area.scene; bbox = Rect2f(20, top - 140, 100, 30), text = "a")
        Grafico.EditorPanel.content_height!(area, 180)
        red_rows() = count(c -> c.r > 0.9 && c.g < 0.1, Makie.colorbuffer(window; px_per_unit = 1)[:, 10])
        @test red_rows() == 50
        ev = Makie.events(window)
        ## A turn of the wheel moves the contents over some frames.
        turn(steps) = (ev.scroll[] = (0.0, steps); Grafico.EditorPanel.advance!(area, time() + 10))
        ev.mouseposition[] = (60.0, 120.0)
        turn(-1.0)
        @test red_rows() == 50
        ev.mouseposition[] = (60.0, 55.0)
        turn(-1.0)
        @test red_rows() == 20
        ## The contents end 80 points below the window.
        turn(-10.0)
        @test red_rows() == 0
        ev.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.press)
        @test field.focused[]
        ev.mousebutton[] = Makie.MouseButtonEvent(Mouse.left, Mouse.release)

        Grafico.EditorPanel.scroll!(area, 0)
        @test red_rows() == 50
        Grafico.EditorPanel.set_visible!(area, false)
        @test red_rows() == 0
        Grafico.EditorPanel.set_visible!(area, true)
        @test red_rows() == 50
    end

    @testset "High-throughput streaming & large-N LOD rendering" begin
        # 1) Large-N (>100k) monotonic-X line is simplified and keeps its spikes
        n_lod = 200_000
        xs_lod = collect(Float32, range(0.0f0, 100.0f0; length = n_lod))
        ys_lod = sin.(xs_lod .* 0.5f0)
        ys_lod[50_000] = 6.0f0
        ys_lod[150_000] = -6.0f0
        fig_lod = Figure(size = (480, 240))
        ax_lod = Axis(fig_lod[1, 1])
        lines!(ax_lod, xs_lod, ys_lod; color = :royalblue, linewidth = 2)
        ylims!(ax_lod, -7.0, 7.0)
        img_lod = Makie.colorbuffer(fig_lod; update = true)
        @test size(img_lod) == (240, 480)
        @test count(c -> c.r < 0.4 && c.b > 0.6, img_lod) > 100

        # 2) 60-frame Observable streaming updates produce distinct changing renders cleanly
        n_stream = 1024
        xs_s = collect(Float32, range(0.0f0, 2.0f0 * Float32(pi); length = n_stream))
        pts_obs = Observable(Point2f.(xs_s, sin.(xs_s)))
        fig_s = Figure(size = (320, 200))
        ax_s = Axis(fig_s[1, 1])
        lines!(ax_s, pts_obs; color = :crimson, linewidth = 3)
        ylims!(ax_s, -1.5, 1.5)
        img_start = copy(Makie.colorbuffer(fig_s; update = true))
        for frame_i in 1:60
            phase = Float32(frame_i) * 0.1f0
            buf = pts_obs.val
            for j in eachindex(xs_s)
                buf[j] = Point2f(xs_s[j], sin(xs_s[j] + phase))
            end
            notify(pts_obs)
            Makie.colorbuffer(fig_s; update = true)
        end
        img_end = Makie.colorbuffer(fig_s; update = true)
        @test size(img_end) == (200, 320)
        @test img_start != img_end
    end

    ## The Rust viewer needs 160 MB in one buffer for this, and Mesa, which draws without a graphics card, allows 128 MB.
    VIEWER === :rust && !Sys.isapple() || @testset "A picture shows the last one of 10 million markers" begin
        ## Only the last marker is within the limits of the axis.
        points = fill(Point2f(-1, -1), 10_000_000)
        points[end] = Point2f(0.5, 0.5)
        fig = Figure(size = (200, 200))
        ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
        hidedecorations!(ax)
        scatter!(ax, points; color = :red, markersize = 20)
        picture = Makie.colorbuffer(fig; update = true)
        @test 100 < count(c -> c.r > 0.8 && c.g < 0.2, picture) < 200
        close(Makie.getscreen(fig.scene))
    end

    @testset "Edits of the marks, the layout and the legend of a figure" begin
        # 1. Mark lines of a Grafico plot, and a fit that follows the input
        xs = collect(range(0.0, 5.0; length = 20))
        d1 = (x = xs, y = 2.0 .* xs .+ 1.0)
        d2 = (x = xs, y = 4.0 .* xs .+ 2.0)

        decl = Grafico.@plot mapping(:x, :y) begin
            f = apply([:x, :y] => line_fit)
            visual(Scatter; color = :steelblue, markersize = 10)
            f * visual(Lines; color = :crimson)
        end
        input = Observable{Any}(d1)
        fig = Figure(decl, input)
        source = Grafico.graphic(fig)
        scr = display(WgpuMakie.Screen(; visible = false), fig)

        img0 = copy(Makie.colorbuffer(scr; update = true))

        # Add a rectangle mark, move it, hide it and remove it
        edit!(scr, Dict("cmd" => "add_mark", "code" => "T(2, 5) * visual(RectMark; w = 2, h = 6, color = (:gray50, 0.2))"))
        rect_id = only(i for (i, l) in enumerate(source[].lines) if l.layers.layer isa Grafico.AbstractMark)
        img1 = copy(Makie.colorbuffer(scr; update = true))
        @test img1 != img0

        edit!(scr, Dict("cmd" => "move_mark", "id" => rect_id, "handle" => "place", "x" => 2.5, "y" => nothing))
        @test occursin("T(2.5, 5) * visual(", repr(source[]))
        img2 = copy(Makie.colorbuffer(scr; update = true))
        @test img2 != img1

        # New data updates the points and the fit
        input[] = d2
        img_d2 = copy(Makie.colorbuffer(scr; update = true))
        @test img_d2 != img2

        edit!(scr, Dict("cmd" => "set_layer_visible", "layer_id" => rect_id, "visible" => false))
        img_hidden = copy(Makie.colorbuffer(scr; update = true))
        @test img_hidden != img_d2
        edit!(scr, Dict("cmd" => "remove_layer", "layer_id" => rect_id))
        @test !any(l -> l.layers.layer isa Grafico.AbstractMark, source[].lines)
        close(scr)

        # 2. Multi-panel plain Makie layout, legend move, split resize, and brushing
        fig_m = Figure(size = (800, 480))
        ax_l = Axis(fig_m[1, 1]; title = "L")
        ax_r = Axis(fig_m[1, 2]; title = "R")
        pl_s = scatter!(ax_l, [1.0, 2.0, 5.0, 6.0], [2.0, 4.0, 8.0, 9.0]; color = :blue, markersize = 14, label = "pts")
        lines!(ax_r, 1:5, 1:5; color = :orange, label = "line")
        Legend(fig_m[1, 3], ax_l)
        Colorbar(fig_m[2, 1:2]; vertical = false, limits = (0, 1))

        Grafico.editor(fig_m)
        mscr = show_figure(fig_m)

        lmeta = WgpuMakie._extract_layout_meta(mscr, fig_m)
        @test length(lmeta["blocks"]) == 4
        @test any(s -> s["is_vertical"] == true && s["index"] == UInt32(1), lmeta["splits"])
        leg_block = only(filter(b -> b["kind"] == "legend", lmeta["blocks"]))
        @test isnothing(leg_block["parent_id"])

        m_before = copy(Makie.colorbuffer(mscr; update = true))

        # Resize vertical split cleanly
        edit!(mscr, Dict(
                "cmd" => "change_layout",
                "change" => Dict(
                    "kind" => "resize_split",
                    "grid_id" => only(lmeta["splits"])["grid_id"],
                    "is_vertical" => true,
                    "index" => 1,
                    "share" => 0.72f0,
                ),
            ))
        m_split = copy(Makie.colorbuffer(mscr; update = true))
        @test m_split != m_before
        @test widths(ax_l.layoutobservables.computedbbox[])[1] > widths(ax_r.layoutobservables.computedbbox[])[1] * 1.5

        # Move the legend inside the right plot
        edit!(mscr, Dict(
                "cmd" => "change_layout",
                "change" => Dict(
                    "kind" => "move_block",
                    "block_id" => leg_block["block_id"],
                    "place" => Dict(
                        "at" => "inside",
                        "target_id" => UInt64(objectid(ax_r)),
                        "bbox_px" => Float32[600, 300, 80, 40],
                    ),
                ),
            ))
        lmeta2 = WgpuMakie._extract_layout_meta(mscr, fig_m)
        leg_block2 = only(filter(b -> b["kind"] == "legend", lmeta2["blocks"]))
        @test leg_block2["parent_id"] == UInt64(objectid(ax_r))

        # Legend click forwards pointer events and toggles series visibility cleanly
        lmeta_cur = WgpuMakie._extract_layout_meta(mscr, fig_m)
        leg_cur = only(filter(b -> b["kind"] == "legend", lmeta_cur["blocks"]))
        leg_cx = Float64(leg_cur["bbox_px"][1] + leg_cur["bbox_px"][3] * 0.5)
        leg_cy = Float64(leg_cur["bbox_px"][2] + leg_cur["bbox_px"][4] * 0.5)
        @test pl_s.visible[] == true
        click!(mscr, (leg_cx, leg_cy))
        @test pl_s.visible[] == false
        click!(mscr, (leg_cx, leg_cy))
        @test pl_s.visible[] == true

        close(mscr)
    end

    @testset "A figure on a screen of its own keeps its editor" begin
        fig = Figure(@plot data((; x = 1:3, y = 1:3)) * mapping(:x, :y) * visual(Scatter))
        screen = display(WgpuMakie.Screen(; visible = false), fig)
        @test screen.figure === fig
        close(screen)
    end

    @testset "An edit changes a setting of an axis, and one that fails leaves the axis as it was" begin
        fig_i = Makie.Figure(size = (640, 480))
        Grafico.editor(fig_i)
        ax_i = Makie.Axis(fig_i[1, 1])
        Makie.lines!(ax_i, 0.0:0.5:10.0, 0.0:0.5:10.0; color = :blue, linewidth = 12)
        scr_i = display(WgpuMakie.Screen(; visible = false), fig_i)

        edit!(scr_i, Dict(
                "cmd" => "set_axis_attr",
                "axis_id" => UInt64(objectid(ax_i)),
                "key" => "topspinevisible",
                "expr" => "false",
            ))
        @test ax_i.topspinevisible[] == false

        # Invalid log10 xscale rolls back axis scale, transform_func, and limits cleanly
        Makie.xlims!(ax_i, -1.0, 8.0)
        lims_before_log = ax_i.finallimits[]
        edit!(scr_i, Dict(
                "cmd" => "set_axis_attr",
                "axis_id" => UInt64(objectid(ax_i)),
                "key" => "xscale",
                "expr" => "log10",
            ))
        @test !isnothing(editor(scr_i).error)
        @test ax_i.xscale[] === identity
        @test ax_i.scene.transformation.transform_func[] == (identity, identity)
        @test ax_i.finallimits[] == lims_before_log

        close(scr_i)
    end

    @testset "A click with Ctrl resets a 3D axis" begin
        fig3 = Makie.Figure(size = (700, 520))
        ax3 = Makie.Axis3(fig3[1, 1])
        xs = range(-2, 2; length = 12)
        Makie.surface!(ax3, xs, xs, [sin(x) * cos(y) for x in xs, y in xs]; colormap = :plasma)
        scr3 = show_figure(fig3)

        # A click with Ctrl resets Axis3 view angles and zoom
        vp3 = Makie.viewport(ax3.scene)[]
        cx = Float64(minimum(vp3)[1] + 0.5 * widths(vp3)[1])
        cy = Float64(minimum(vp3)[2] + 0.5 * widths(vp3)[2])
        click!(scr3, (cx, cy))
        orig_el = Float64(ax3.elevation[])
        orig_az = Float64(ax3.azimuth[])
        orig_zm = Float64(ax3.zoom_mult[])
        ax3.elevation[] = orig_el + 0.4
        ax3.azimuth[] = orig_az + 0.5
        ax3.zoom_mult[] = orig_zm * 1.4
        click!(scr3, (cx, cy); ctrl = true)
        @test isapprox(Float64(ax3.elevation[]), orig_el; atol = 1e-6)
        @test isapprox(Float64(ax3.azimuth[]), orig_az; atol = 1e-6)
        @test isapprox(Float64(ax3.zoom_mult[]), orig_zm; atol = 1e-6)
        close(scr3)
    end

    @testset "A scroll with x held zooms x alone on an axis made after display, as in the REPL" begin
        fig = Figure(size = (400, 300))
        scr = show_figure(fig)
        ax = lines(fig[1, 1], 1:10, 1:10).axis
        ## The viewer hears of the new axis.
        Makie.colorbuffer(scr)
        before = ax.targetlimits[]
        key!(scr, Keyboard.x, true)
        after = scroll_over!(scr, ax, (0, 1))
        key!(scr, Keyboard.x, false)
        @test widths(after)[1] < widths(before)[1]
        @test widths(after)[2] ≈ widths(before)[2]
        close(scr)
    end

    @testset "With scroll = :pan, a scroll moves the axis and Ctrl + scroll zooms" begin
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1])
        lines!(ax, 1:10, 1:10)
        scr = show_figure(fig; scroll = :pan)
        @test ax.interactions[:scrollzoom][2] isa WgpuMakie.ScrollPan
        before = ax.targetlimits[]
        # A turn of the wheel away from the user moves the content down, so the limits go up.
        moved = scroll_over!(scr, ax, (0, 1))
        @test widths(moved) ≈ widths(before)
        @test minimum(moved)[2] > minimum(before)[2]
        @test minimum(moved)[1] ≈ minimum(before)[1]
        # A swipe to the right moves the content right, so the limits go left.
        key!(scr, Keyboard.y, true)
        moved_again = scroll_over!(scr, ax, (1, 1))
        key!(scr, Keyboard.y, false)
        @test minimum(moved_again)[2] > minimum(moved)[2]
        @test minimum(moved_again)[1] ≈ minimum(moved)[1]
        moved_left = scroll_over!(scr, ax, (1, 0))
        @test minimum(moved_left)[1] < minimum(moved_again)[1]
        zoomed = scroll_over!(scr, ax, (0, 1); ctrl = true)
        @test widths(zoomed)[1] < widths(moved_left)[1]
        # Back to `:zoom`, the axis gets Makie's own zoom again.
        config = deepcopy(scr.config)
        config.scroll = :zoom
        Makie.apply_screen_config!(scr, config, fig.scene)
        @test ax.interactions[:scrollzoom][2] isa Makie.ScrollZoom
        close(scr)
    end

    @testset "Makie sees the keys pressed in the viewer" begin
        fig = Figure(size = (400, 300))
        scr = show_figure(fig)
        typed = Char[]
        on(c -> push!(typed, c), events(fig).unicode_input)
        key!(scr, Keyboard.x, true; text = 'x')
        @test ispressed(fig.scene, Keyboard.x)
        @test events(fig).keyboardbutton[] == Makie.KeyEvent(Keyboard.x, Keyboard.press)
        key!(scr, Keyboard.x, true; text = 'x')
        @test events(fig).keyboardbutton[].action == Keyboard.repeat
        key!(scr, Keyboard.x, false)
        @test !ispressed(fig.scene, Keyboard.x)
        key!(scr, Keyboard.left, true)
        @test ispressed(fig.scene, Keyboard.left)
        @test typed == ['x', 'x']
        close(scr)
    end

    @testset "Zooming updates shifted scene viewports on multi-subplot layouts" begin
        fig_z = Makie.Figure(size = (960, 480))
        ax1 = Makie.Axis(fig_z[1, 1]; title = "Heatmap", xlabel = "x", ylabel = "y")
        xs = range(-2, 2; length = 40)
        ys = range(-2, 2; length = 40)
        mat = [exp(-(x^2 + y^2)) * cos(3x) for x in xs, y in ys]
        hm = Makie.heatmap!(ax1, xs, ys, mat; colormap = :inferno)
        Makie.Colorbar(fig_z[1, 2], hm)
        ax2 = Makie.Axis(fig_z[1, 3]; title = "RGBA Image", aspect = Makie.DataAspect())
        img_data = [RGBAf(i / 32, j / 32, 0.5f0, 1.0f0) for i in 1:32, j in 1:32]
        Makie.image!(ax2, img_data)

        scr_z = display(WgpuMakie.Screen(; visible = false), fig_z)

        vp1_before = Makie.viewport(ax1.scene)[]
        # Zoom in so y-tick labels widen ("-1,0,1" -> "-0.25,0.00,0.25,0.50,0.75") and shift viewports right
        ax1.targetlimits[] = Makie.Rect2d(-0.52, -0.24, 0.66, 1.02)
        vp1_after = Makie.viewport(ax1.scene)[]
        @test minimum(vp1_after)[1] > minimum(vp1_before)[1] + 2.0f0

        buf = Makie.colorbuffer(scr_z)
        h_px, w_px = size(buf)
        left_spine_x = round(Int, minimum(vp1_after)[1])
        mid_y_topdown = clamp(h_px - round(Int, minimum(vp1_after)[2] + 0.5 * widths(vp1_after)[2]), 1, h_px)
        outside_x = clamp(left_spine_x - 6, 1, w_px)
        px_out = buf[mid_y_topdown, outside_x]
        @test Float64(Colors.red(px_out)) > 0.9
        @test Float64(Colors.green(px_out)) > 0.9
        @test Float64(Colors.blue(px_out)) > 0.9
        close(scr_z)
    end

    @testset "Grafico figure auto-promotion, legend click toggle, and live theme" begin
        rows_g = [
            (x = x, y = sin(x) + offset, series = label)
            for (label, offset) in (("alpha", 0.0), ("beta", 1.2))
            for x in range(0.0, 2pi; length = 30)
        ]
        spec_g = @plot data(rows_g) * mapping(:x, :y; color = binned(:series)) begin
            visual(Lines; linewidth = 2.5)
            visual(Scatter; markersize = 8)
            Theme(Legend = (; position = :inside))
        end
        fig_g = Figure(spec_g)
        scr_g = show_figure(fig_g)

        snap_g = editor_state(scr_g)
        @test snap_g["has_grafico"] == true
        @test Grafico.graphic(fig_g) !== nothing
        @test isnothing(editor(scr_g).error)

        function _find_legend_label(gl::Makie.GridLayout, target::String)
            for gc in gl.content
                item = gc.content
                if item isa Makie.Label && string(item.text[]) == target
                    return item
                elseif item isa Makie.GridLayout
                    found = _find_legend_label(item, target)
                    found === nothing || return found
                end
            end
            return nothing
        end

        function _atomic_data_plots(ax::Makie.Axis)
            out = Makie.AbstractPlot[]
            function _walk(p)
                if p isa Makie.Lines || p isa Makie.Scatter
                    push!(out, p)
                end
                for c in p.plots
                    _walk(c)
                end
            end
            for p in ax.scene.plots
                _walk(p)
            end
            return out
        end

        leg_g = only(filter(b -> b isa Makie.Legend, fig_g.content))
        ax_g = only(filter(b -> b isa Makie.Axis, fig_g.content))
        lbl_alpha = _find_legend_label(leg_g.grid, "alpha")
        @test !isnothing(lbl_alpha)

        bb = lbl_alpha.layoutobservables.computedbbox[]
        cx = Float64(minimum(bb)[1] + 0.5 * widths(bb)[1])
        cy = Float64(minimum(bb)[2] + 0.5 * widths(bb)[2])

        data_plts = _atomic_data_plots(ax_g)
        @test length(data_plts) == 4
        @test all(p -> Bool(p.visible[]), data_plts)

        click!(scr_g, (cx, cy))
        hidden_plts = filter(p -> !Bool(p.visible[]), data_plts)
        shown_plts = filter(p -> Bool(p.visible[]), data_plts)
        @test length(hidden_plts) == 2
        @test count(p -> p isa Makie.Lines, hidden_plts) == 1
        @test count(p -> p isa Makie.Scatter, hidden_plts) == 1
        @test length(shown_plts) == 2
        @test count(p -> p isa Makie.Lines, shown_plts) == 1
        @test count(p -> p isa Makie.Scatter, shown_plts) == 1

        click!(scr_g, (cx, cy))
        @test all(p -> Bool(p.visible[]), data_plts)

        # Working Style tab commands: legend show/hide and live theme
        edit!(scr_g, Dict("cmd" => "set_legend", "key" => "show", "expr" => "false"))
        @test isempty(filter(b -> b isa Makie.Legend, fig_g.content))

        edit!(scr_g, Dict("cmd" => "set_legend", "key" => "show", "expr" => "true"))
        @test length(filter(b -> b isa Makie.Legend, fig_g.content)) == 1

        edit!(scr_g, Dict("cmd" => "set_theme", "base" => "dark", "key" => nothing, "expr" => nothing))
        @test isnothing(editor(scr_g).error)
        bg_dark = Makie.to_color(fig_g.scene.backgroundcolor[])
        @test Float64(Colors.red(bg_dark)) < 0.25
        ax_now = only(filter(b -> b isa Makie.Axis, fig_g.content))
        @test Float64(Colors.red(Makie.to_color(ax_now.xticklabelcolor[]))) > 0.35

        edit!(scr_g, Dict("cmd" => "set_theme", "base" => "dark", "key" => "fontsize", "expr" => "20"))
        @test isnothing(editor(scr_g).error)
        @test ax_now.xlabelsize[] == 20
        @test only(filter(b -> b isa Makie.Legend, fig_g.content)).labelsize[] == 20

        edit!(scr_g, Dict("cmd" => "set_theme", "base" => nothing, "key" => "fontsize", "expr" => nothing))
        @test isnothing(editor(scr_g).error)
        bg_reset = Makie.to_color(fig_g.scene.backgroundcolor[])
        @test Float64(Colors.red(bg_reset)) > 0.9
        @test Float64(Colors.red(Makie.to_color(ax_now.xticklabelcolor[]))) < 0.1
        @test ax_now.xlabelsize[] != 20
        close(scr_g)
    end

    @testset "Mapping switches, scene/plot pruning, and magenta regression" begin
        xs_m = collect(range(0.1, 10.0; length = 40))
        rows_m = vcat(
            [(x = x, signal = sin(x) + 1.4, series = "alpha", phase = round(mod(x, 2pi); digits = 3)) for x in xs_m],
            [(x = x, signal = 0.7 * cos(1.5 * x) + 1.8, series = "beta", phase = round(mod(1.5 * x, 2pi); digits = 3)) for x in xs_m],
        )
        spec_m = @plot data(rows_m) * mapping(:x => "Time (s)", :signal => "Signal (V)"; color = binned(:series)) begin
            visual(Scatter; markersize = 9)
            visual(Lines; linewidth = 2)
            Scales(color = (; categories = ["alpha", "beta"]))
            Axes(x = (; scale = identity))
            Theme(Legend = (; position = :right))
            Inspector(:series; title = "Signal Trace", digits = 4)
        end
        fig_m = Figure(spec_m)
        scr_m = display(WgpuMakie.Screen(; visible = false), fig_m)

        for (value, col) in (":phase" => "phase", ":signal" => "signal", "binned(:series)" => "series", ":x" => "x")
            edit!(scr_m, Dict(
                    "cmd" => "set_mapping",
                    "layer_id" => nothing,
                    "role" => "x",
                    "value_expr" => value,
                    "label" => nothing,
                    "transform_expr" => nothing,
                ))
            @test isnothing(editor(scr_m).error)
            ax_cur = last(filter(b -> b isa Makie.Axis, fig_m.content))
            @test ax_cur.xlabel[] == col
        end

        buf = Makie.colorbuffer(scr_m)
        magenta_px = count(px -> red(px) > 0.8 && green(px) < 0.2 && blue(px) > 0.8, buf)
        @test magenta_px == 0
        @test count_non_white(buf) > 300

        # Additional edits should not leak scenes or plots in the viewer
        edit!(scr_m, Dict("cmd" => "set_legend", "key" => "position", "expr" => ":inside"))
        edit!(scr_m, Dict("cmd" => "set_theme", "base" => "dark", "key" => nothing, "expr" => nothing))
        edit!(scr_m, Dict("cmd" => "set_theme", "base" => "black", "key" => nothing, "expr" => nothing))
        edit!(scr_m, Dict("cmd" => "set_theme", "base" => nothing, "key" => nothing, "expr" => nothing))
        edit!(scr_m, Dict("cmd" => "set_layer_visible", "layer_id" => 1, "visible" => false))
        edit!(scr_m, Dict("cmd" => "set_layer_visible", "layer_id" => 1, "visible" => true))
        @test isnothing(editor(scr_m).error)
        # Makie keeps the blocks that a new plot no longer uses, to reuse them; the same edits again
        # reuse them and add no scenes or plots
        known = count_parts(scr_m)
        for (cmd, value) in (("set_theme", "dark"), ("set_theme", "black"), ("set_theme", nothing),
                ("set_layer_visible", false), ("set_layer_visible", true))
            command = cmd == "set_theme" ? Dict("cmd" => cmd, "base" => value, "key" => nothing, "expr" => nothing) :
                Dict("cmd" => cmd, "layer_id" => 1, "visible" => value)
            edit!(scr_m, command)
        end
        @test all(count_parts(scr_m) .<= known)

        # Cross-kind color mapping switch preserves Scales(color=(; categories=...)) without error
        for value in (":signal", "binned(:series)")
            edit!(scr_m, Dict(
                    "cmd" => "set_mapping",
                    "layer_id" => nothing,
                    "role" => "color",
                    "value_expr" => value,
                    "label" => nothing,
                    "transform_expr" => nothing,
                ))
            @test isnothing(editor(scr_m).error)
        end

        # Live :latexfonts font switch + reset
        _collect_selected_fonts(sc) = begin
            out = String[]
            visit(pl) = begin
                haskey(pl.attributes, :selected_font) && push!(out, string(pl.attributes[:selected_font][]))
                for ch in pl.plots
                    visit(ch)
                end
            end
            for pl in sc.plots
                visit(pl)
            end
            for ch in sc.children
                append!(out, _collect_selected_fonts(ch))
            end
            return out
        end
        edit!(scr_m, Dict("cmd" => "set_theme", "base" => "latexfonts", "key" => nothing, "expr" => nothing))
        @test isnothing(editor(scr_m).error)
        ltx_fonts = _collect_selected_fonts(fig_m.scene)
        @test !isempty(ltx_fonts) && all(f -> occursin("NewComputerModern", f), ltx_fonts)
        edit!(scr_m, Dict("cmd" => "set_theme", "base" => nothing, "key" => nothing, "expr" => nothing))
        reset_fonts = _collect_selected_fonts(fig_m.scene)
        @test !isempty(reset_fonts) && all(f -> occursin("TeX Gyre Heros", f), reset_fonts)

        # A legend moved inside and back to the right has no alignment left, and lands at its preview
        legend_m() = only(filter(b -> b isa Makie.Legend, fig_m.content))
        function move_legend(place)
            WgpuMakie._extract_layout_meta(scr_m, fig_m)
            change = Dict("kind" => "move_block", "block_id" => UInt64(objectid(legend_m())), "place" => place)
            preview = Dict(only(Grafico.editor(fig_m)(Dict("cmd" => "preview_layout", "changes" => [change]))))[change["block_id"]]
            edit!(scr_m, Dict("cmd" => "change_layout", "change" => change))
            return preview
        end
        ax_id = UInt64(objectid(first(filter(b -> b isa Makie.Axis, fig_m.content))))
        move_legend(Dict("at" => "inside", "target_id" => ax_id, "bbox_px" => Float32[300, 300, 60, 40]))
        @test haskey(Grafico.graphic(fig_m)[].theme.settings.Legend, :halign)
        preview_right = move_legend(Dict("at" => "beside_all", "side" => "right"))
        @test !haskey(Grafico.graphic(fig_m)[].theme.settings.Legend, :halign)
        @test !haskey(Grafico.graphic(fig_m)[].theme.settings.Legend, :valign)
        @test all(abs.(preview_right .- WgpuMakie._block_bbox_px(legend_m())) .< 6.0f0)

        close(scr_m)
    end

    # A window needs a screen: macOS, Windows, or a display server on Linux.
    if Sys.isapple() || Sys.iswindows() || haskey(ENV, "DISPLAY") || haskey(ENV, "WAYLAND_DISPLAY")
        @testset "display(fig) shows each new figure in the open window" begin
            first_fig = Figure()
            scatter(first_fig[1, 1], 1:10; color = :red, markersize = 30)
            display(first_fig; visible = true)
            first_screen = Makie.getscreen(first_fig.scene)
            window = window_of(first_screen)
            is_red(c) = red(c) > 0.7 && green(c) < 0.3 && blue(c) < 0.3
            @test count(is_red, Makie.colorbuffer(first_screen)) > 0

            second_fig = Figure()
            lines(second_fig[1, 1], 1:10)
            display(second_fig; visible = true)
            second_screen = Makie.getscreen(second_fig.scene)
            @test window_of(second_screen) === window
            @test isopen(second_screen)
            @test !isopen(first_screen)
            @test isnothing(Makie.getscreen(first_fig.scene))
            # The window draws the second figure alone.
            @test count(is_red, Makie.colorbuffer(second_screen)) == 0

            # A screen of its own opens a window of its own.
            own_screen = display(WgpuMakie.Screen(; visible = true), Figure())
            @test window_of(own_screen) !== window
            @test isopen(second_screen)
            close(own_screen)

            # The first figure takes the window back.
            display(first_fig; visible = true)
            @test window_of(Makie.getscreen(first_fig.scene)) === window
            @test !isopen(second_screen)

            # Once the window is closed, the next figure opens a new one.
            close(Makie.getscreen(first_fig.scene))
            third_fig = Figure()
            display(third_fig; visible = true)
            third_screen = Makie.getscreen(third_fig.scene)
            @test isopen(third_screen) && window_of(third_screen) !== window
            close(third_screen)
        end
    end

    WgpuMakie.activate!(; viewer = :julia)
end

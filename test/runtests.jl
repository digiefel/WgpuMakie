# The test argument "desktop" runs only the tests of the Julia viewer, which need no Rust.
include("desktop.jl")
include("viewer.jl")
include("memory.jl")
include("julia_screen.jl")
"desktop" in ARGS && exit()

using Test
using WgpuMakie
using Colors
using GeometryBasics

using Grafico

# A plot evaluates its code again in `Main` when the editor changes it, so its functions live here.
line_fit(x, y) = (a = hcat(x, one.(x)) \ y; (; x, y = a[1] .* x .+ a[2]))

function count_non_white(img)
    return count(c -> (red(c) < 0.96 || green(c) < 0.96 || blue(c) < 0.96), img)
end

# What the viewer gets about the tooltips of a plot.
inspector_meta(plot) = (batch = WgpuMakie.Batch(); batch.messages = 1; map = WgpuMakie.open!(batch);
    WgpuMakie.inspector!(batch, plot); WgpuMakie.close!(batch, map); only(WgpuMakie.messages(batch))["inspector"])

# What the viewer gets about an axis.
axis_meta(ax) = (batch = WgpuMakie.Batch(); WgpuMakie.axis_message!(batch, ax); only(WgpuMakie.messages(batch))["axis"])

@testset "WgpuMakie Phase 1A" begin
    @test Makie.current_backend() === WgpuMakie
    # The sizes below are in pixels, so one pixel for each unit of the figure.
    WgpuMakie.activate!(; visible = false, px_per_unit = 1)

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
        WgpuMakie.flush_updates!(screen; reconcile_tree = true)
        background.color = :green
        Makie.colorbuffer(screen)
        ## The viewer sorts the plots again when one arrives.
        scatter!(after, Point2f(10, 10); color = :black, markersize = 1)
        WgpuMakie.flush_updates!(screen; reconcile_tree = true)
        @test reds() == shown
        close(screen)
    end

    @testset "A plot added to a drawn figure can get its inspector label later" begin
        fig, ax, _ = scatter(1:3, 1:3)
        Makie.colorbuffer(fig)
        screen = Makie.getscreen(fig.scene)
        plot = lines!(ax, 1:3, 3:-1:1)
        WgpuMakie.flush_updates!(screen)
        plot.inspector_label = (_, index, _) -> "Point $index"
        WgpuMakie.flush_updates!(screen)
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
        fig = Grafico.figure(spec)
        img = Makie.colorbuffer(fig)
        @test size(img, 1) > 100 && size(img, 2) > 100
        @test count_non_white(img) > 500
        scr = Makie.getscreen(fig.scene)
        !isnothing(scr) && close(scr)
    end

    @testset "Grafico inspector metadata + plot and input updates" begin
        rows1 = (x = Float64.(1:6), y = Float64.(1:6) .^ 2, grp = [iseven(i) ? "even" : "odd" for i in 1:6])
        rows2 = (x = Float64.(1:6), y = 10.0 .- Float64.(1:6), grp = rows1.grp)
        spec = @plot mapping(:x => "X val", :y => "Y val"; color = binned(:grp)) begin
            visual(Scatter; markersize = 10)
            Inspector(:color; title = "Run 1")
        end
        input = Observable{Any}(rows1)
        fig = Grafico.figure(spec, input)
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
        meta = inspector_meta(leaf_scatter)
        @test meta["label"] == "Run 1"
        @test meta["xlabel"] == "X val"
        @test meta["ylabel"] == "Y val"
        @test !isempty(meta["fields"])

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
        fig = Grafico.figure(spec)
        img1 = Makie.colorbuffer(fig)
        scr = Makie.getscreen(fig.scene)
        @test !isnothing(scr)

        snap = WgpuMakie._build_editor_snapshot(scr)
        @test snap["has_grafico"] == true
        @test snap["available_columns"] == ["grp", "x", "y"]
        @test startswith(snap["code"], "@plot data(")

        # An edit typed in the GUI changes the plot, whose code holds the value of the expression
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_visual", "layer_id" => 1, "key" => "markersize", "expr" => "6 * 4"),
        ))
        @test scr.last_editor_error === nothing
        @test occursin("markersize = 24", repr(Grafico.graphic(fig)[]))
        img2 = Makie.colorbuffer(fig; update = true)
        @test img1 != img2

        # Add, toggle visibility, reorder, and remove layer + coord, legend, theme, inspector
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "add_layer", "plottype_expr" => "Lines"),
        ))
        @test length(Grafico.graphic(fig)[].lines) == 2

        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "move_layer", "layer_id" => 2, "delta" => -1),
        ))
        @test occursin(r"visual\(Lines\)\n.*visual\(Scatter", repr(Grafico.graphic(fig)[]))

        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_coord", "key" => "xscale", "expr" => "log10"),
        ))
        ax = first(c for c in fig.content if c isa Axis)
        @test ax.xscale[] === log10

        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_legend", "key" => "position", "expr" => ":bottom"),
        ))
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => "dark", "key" => "fontsize", "expr" => "15"),
        ))
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "request_code", "include_imports" => true, "include_figure" => true),
        ))
        @test scr.editor_include_imports == true
        @test scr.editor_include_figure == true
        full_code = WgpuMakie._build_editor_snapshot(scr)["code"]
        @test startswith(full_code, "using Makie, Grafico")
        @test occursin("fig = figure(plot)", full_code)

        # Syntax error resilience: invalid expression records error without crashing or dropping plot
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_visual", "layer_id" => 1, "key" => "markersize", "expr" => "1 + * )"),
        ))
        @test scr.last_editor_error !== nothing

        # Valid edit clears error state; the Scatter line is now the second line
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_visual", "layer_id" => 2, "key" => "markersize", "expr" => "12"),
        ))
        @test scr.last_editor_error === nothing
        close(scr)

        # Plain Makie fallback editing (axes + plot attributes) + custom callback tooltip
        pfig = Figure(size = (400, 300))
        pax = Axis(pfig[1, 1]; title = "Before", xlabel = "t")
        pplt = scatter!(pax, [1.0, 2.0, 3.0], [1.0, 4.0, 9.0]; markersize = 10, color = :steelblue,
            inspector_label = (_, idx, pos) -> "cb:$idx")
        pimg1 = Makie.colorbuffer(pfig)
        pscr = Makie.getscreen(pfig.scene)
        @test WgpuMakie._build_editor_snapshot(pscr)["has_grafico"] == false

        aid = UInt64(objectid(pax))
        pid = UInt64(objectid(pplt))
        WgpuMakie._handle_viewer_event!(pscr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_axis_attr", "axis_id" => aid, "key" => "title", "expr" => "\"After\""),
        ))
        @test pax.title[] == "After"
        WgpuMakie._handle_viewer_event!(pscr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_plot_attr", "plot_id" => pid, "key" => "markersize", "expr" => "28"),
        ))
        @test all(==(28), pplt.markersize[])
        pimg2 = Makie.colorbuffer(pfig; update = true)
        @test pimg1 != pimg2

        # Custom inspector callback reply does not throw
        WgpuMakie._handle_viewer_event!(pscr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "request_custom_tooltip", "plot_id" => pid, "element_index" => 1, "pos" => [2.0, 4.0, 0.0]),
        ))
        close(pscr)
    end

    include("editor_panel.jl")

    @testset "Undo and redo edits" begin
        edit(screen, cmd; settings...) = WgpuMakie._handle_editor_command!(screen,
            Dict{String, Any}("cmd" => cmd, (string(k) => v for (k, v) in settings)...))
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1]; title = "Wind")
        dots = scatter!(ax, 1:3; color = :red)
        @test_throws ArgumentError WgpuMakie.undo!(fig)
        Makie.colorbuffer(fig)
        screen = Makie.getscreen(fig.scene)
        @test !WgpuMakie.undo!(fig)
        edit(screen, "set_axis_attr"; axis_id = objectid(ax), key = "title", expr = "\"Rain\"")
        ## A drag sends many edits of one setting, and they are undone together.
        for color in (":blue", ":green")
            edit(screen, "set_plot_attr"; plot_id = objectid(dots), key = "color", expr = color)
        end
        edit(screen, "add_mark"; axis_id = objectid(ax), code = "hlines!(ax, 2)")
        edit(screen, "set_layout_attr"; key = "colgaps", expr = "3")
        ## An edit that fails is not in the history.
        edit(screen, "set_plot_attr"; plot_id = objectid(dots), key = "color", expr = "no_such_name")
        shown() = (ax.title[], dots.color[] == Makie.to_color(:red), length(ax.scene.plots))
        @test shown() == ("Rain", false, 2)
        foreach(_ -> @test(WgpuMakie.undo!(fig)), 1:2)
        @test shown() == ("Rain", false, 1)
        @test WgpuMakie.undo!(fig)
        @test shown() == ("Rain", true, 1)
        @test WgpuMakie.undo!(fig)
        @test shown() == ("Wind", true, 1)
        @test !WgpuMakie.undo!(fig)
        foreach(_ -> WgpuMakie.redo!(fig), 1:4)
        @test shown() == ("Rain", false, 2)
        WgpuMakie.undo!(fig)
        ## After a new edit, there is nothing to redo.
        edit(screen, "set_axis_attr"; axis_id = objectid(ax), key = "title", expr = "\"Sun\"")
        @test !WgpuMakie.redo!(fig)
        close(screen)

        fig = Grafico.figure(@plot data((; x = 1:3, y = 1:3)) * mapping(:x, :y) * visual(Scatter; markersize = 9))
        Makie.colorbuffer(fig)
        screen = Makie.getscreen(fig.scene)
        source = Grafico.graphic(fig)
        first_plot = source[]
        edit(screen, "set_visual"; layer_id = 1, key = "markersize", expr = "20")
        edit(screen, "add_layer"; plottype_expr = "Lines")
        second_plot = source[]
        WgpuMakie.undo!(fig); WgpuMakie.undo!(fig)
        @test source[] === first_plot
        WgpuMakie.redo!(fig); WgpuMakie.redo!(fig)
        @test source[] === second_plot
        ## The code changes the plot, which undo would take back without a trace.
        source[] = first_plot
        @test !WgpuMakie.undo!(fig)
        close(screen)
    end

    @testset "A scroll area moves its contents, and the pointer finds them there" begin
        ## The area is the lower part of the window, and nothing of its contents shows above it.
        window = Scene(size = (200, 130), camera = campixel!)
        area = WgpuMakie.ScrollArea(Scene(window; viewport = Observable(Rect2i(0, 0, 200, 100)), camera = campixel!))
        top = maximum(area.scene.viewport[])[2]
        ## A red square, and a text field 100 points below it.
        poly!(area.scene, Rect2f(0, top - 50, 200, 50); color = :red)
        field = Makie.Textbox(area.scene; bbox = Rect2f(20, top - 140, 100, 30), stored_string = "a")
        WgpuMakie.content_height!(area, 180)
        red_rows() = count(c -> c.r > 0.9 && c.g < 0.1, Makie.colorbuffer(window; px_per_unit = 1)[:, 10])
        @test red_rows() == 50
        ev = Makie.events(window)
        ## A turn of the wheel moves the contents over some frames.
        turn(steps) = (ev.scroll[] = (0.0, steps); WgpuMakie.advance!(area, time() + 10))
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

        WgpuMakie.scroll!(area, 0)
        @test red_rows() == 50
        WgpuMakie.set_visible!(area, false)
        @test red_rows() == 0
        WgpuMakie.set_visible!(area, true)
        @test red_rows() == 50
    end

    @testset "A new size sends only the plots that it changes" begin
        fig = Figure(size = (600, 400))
        _, lines_plot = lines(fig[1, 1], 1:100, rand(100))
        hist_plot = hist!(Axis(fig[1, 2]), randn(1000); bins = 50)
        pixels = rand(Float32, 100, 100)
        _, image_plot = image(fig[2, 1:2], pixels)
        screen = WgpuMakie.Screen(; visible = false)
        display(screen, fig)
        ## The ids of the plots in the next update.
        function sent_plots()
            msgs = WgpuMakie.messages(WgpuMakie._collect_flush_msgs!(screen, empty!(screen.batch)))
            return Set(msg["plot"]["id"] for msg in msgs if msg["op"] == "upsert_plot")
        end
        id(plot) = UInt64(objectid(plot))
        bars = only(plot for plot in values(screen.id_to_plot) if plot isa Makie.Mesh && Makie.parent_scene(plot) === content(fig[1, 2]).scene)
        data_plots = id.([lines_plot, image_plot, bars])
        sent_plots()
        screen.defer_flush[] = true
        Makie.events(fig).window_area[] = Rect2i(0, 0, 700, 450)
        sent = sent_plots()
        @test !isempty(sent) && isdisjoint(sent, data_plots)
        ## So do new limits.
        limits!(content(fig[2, 1:2]), 10, 60, 10, 60)
        @test isdisjoint(sent_plots(), data_plots)
        ## A new array with the same values is no change.
        lines_plot.arg2 = copy(lines_plot.arg2[])
        @test id(lines_plot) ∉ sent_plots()
        ## A change of the data is sent, also when the array stays the same object.
        pixels[1:50, :] .= 0
        image_plot[1] = pixels
        lines_plot.color = :red
        hist_plot.bins = 20
        @test issubset(data_plots, sent_plots())
        screen.defer_flush[] = false
        close(screen)
    end

    @testset "Two fingers scroll an area, with inertia and elastic ends" begin
        ## A window of 300 points on contents of 1300, moved at given times, in seconds.
        function moved_area(system_coasts)
            area = WgpuMakie.ScrollArea(Scene(size = (400, 300), camera = campixel!))
            WgpuMakie.content_height!(area, 1300)
            area.system_coasts = system_coasts
            return area
        end
        fingers!(area, phase, points, time) =
            WgpuMakie.scrolled!(area, WgpuMakie.FingerScroll{phase}(points), 0.0, time)
        ## The places in the frames after `from`, until the contents rest.
        function frames!(area, from)
            places = Float64[]
            while WgpuMakie.moves(area.motion) && length(places) < 1000
                WgpuMakie.advance!(area, from + 0.01 * (length(places) + 1))
                push!(places, area.scrolled)
            end
            return places
        end
        ## The fingers push the contents up by 20 points in each of ten frames, and leave.
        function flick!(area)
            fingers!(area, :started, 0.0, 0.0)
            foreach(i -> fingers!(area, :moved, -20.0, 0.01i), 1:10)
            fingers!(area, :ended, 0.0, 0.1)
        end

        area = moved_area(false)
        flick!(area)
        @test area.scrolled == 200
        places = frames!(area, 0.1)
        @test issorted(places) && 600 < last(places) < 1000

        ## macOS sends the movement after a flick.
        area = moved_area(true)
        flick!(area)
        @test isempty(frames!(area, 0.1))
        fingers!(area, :started, -15.0, 0.11)
        @test area.scrolled == 215
        ## It carries the contents past their end, and the spring brings them back, whatever macOS sends
        ## after that.
        foreach(i -> fingers!(area, :moved, -100.0, 0.11 + 0.01i), 1:9)
        places = Float64[]
        for i in 1:80
            WgpuMakie.advance!(area, 0.2 + 0.01i)
            ## A busy computer gets some of it late.
            isodd(i ÷ 10) && fingers!(area, :moved, -1.0, 0.2 + 0.01i)
            push!(places, area.scrolled)
        end
        @test maximum(places) > 1010 && last(places) == 1000
        fingers!(area, :ended, 0.0, 1.01)
        @test area.scrolled == 1000

        ## Fingers that pull past the top move the contents about half as far.
        area = moved_area(true)
        fingers!(area, :started, 0.0, 0.0)
        fingers!(area, :moved, 60.0, 0.01)
        @test -35 < area.scrolled < -25
        fingers!(area, :ended, 0.0, 0.02)
        places = frames!(area, 0.02)
        @test issorted(places) && last(places) == 0

        ## A browser smooths the scroll itself, and stops at the ends.
        fingers!(area, :unknown, -40.0, 1.0)
        @test area.scrolled == 40 && isempty(frames!(area, 1.0))
        fingers!(area, :unknown, 90.0, 1.1)
        @test area.scrolled == 0
    end

    @testset "High-throughput streaming & large-N LOD rendering" begin
        WgpuMakie.activate!(; visible = false)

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

    @testset "The viewer reads large arrays where Julia keeps them, until it stops drawing them" begin
        WgpuMakie.activate!(; visible = false)
        before = WgpuMakie.shared_bytes()
        n = 10_000
        fig = Figure(size = (320, 200))
        scatter(fig[1, 1], rand(Float32, n), rand(Float32, n); color = rand(Float32, n))
        img = Makie.colorbuffer(fig; update = true)
        @test size(img) == (200, 320)
        # The positions alone take 12 bytes for each point.
        @test WgpuMakie.shared_bytes() >= before + 12n
        close(Makie.getscreen(fig.scene))
        t0 = time()
        while WgpuMakie.shared_bytes() > before && time() - t0 < 10
            sleep(0.05)
        end
        @test WgpuMakie.shared_bytes() <= before
    end

    @testset "Milestone 2: Annotations, Layout Manipulation & Brushing" begin
        WgpuMakie.activate!(; visible = false)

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
        fig = Grafico.figure(decl, input)
        source = Grafico.graphic(fig)
        scr = WgpuMakie.Screen(fig.scene, WgpuMakie.ScreenConfig("M2", false, 1.0f0, (640, 420), :zoom))
        display(scr, fig.scene; figure = fig)
        WgpuMakie.flush_updates!(scr)

        img0 = copy(Makie.colorbuffer(scr; update = true))

        # Add a rectangle mark, move it, hide it and remove it
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "add_mark", "code" => "T(2, 5) * visual(RectMark; w = 2, h = 6, color = (:gray50, 0.2))"),
        ))
        rect_id = only(i for (i, l) in enumerate(source[].lines) if l.layers.layer isa Grafico.AbstractMark)
        img1 = copy(Makie.colorbuffer(scr; update = true))
        @test img1 != img0

        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "move_mark", "id" => rect_id, "handle" => "place", "x" => 2.5, "y" => nothing),
        ))
        @test occursin("T(2.5, 5) * visual(", repr(source[]))
        img2 = copy(Makie.colorbuffer(scr; update = true))
        @test img2 != img1

        # New data updates the points and the fit
        input[] = d2
        WgpuMakie.flush_updates!(scr)
        img_d2 = copy(Makie.colorbuffer(scr; update = true))
        @test img_d2 != img2

        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_layer_visible", "layer_id" => rect_id, "visible" => false),
        ))
        img_hidden = copy(Makie.colorbuffer(scr; update = true))
        @test img_hidden != img_d2
        WgpuMakie._handle_viewer_event!(scr, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "remove_layer", "layer_id" => rect_id),
        ))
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

        mscr = WgpuMakie.Screen(fig_m.scene, WgpuMakie.ScreenConfig("M2-Layout", false, 1.0f0, (800, 480), :zoom))
        display(mscr, fig_m.scene; figure = fig_m)
        WgpuMakie.flush_updates!(mscr)

        lmeta = WgpuMakie._extract_layout_meta(mscr, fig_m)
        @test length(lmeta["blocks"]) == 4
        @test any(s -> s["is_vertical"] == true && s["index"] == UInt32(1), lmeta["splits"])
        leg_block = only(filter(b -> b["kind"] == "legend", lmeta["blocks"]))
        @test isnothing(leg_block["parent_id"])

        m_before = copy(Makie.colorbuffer(mscr; update = true))

        # Resize vertical split cleanly
        WgpuMakie._handle_viewer_event!(mscr, Dict(
            "op" => "editor_command",
            "command" => Dict(
                "cmd" => "change_layout",
                "undo_id" => 1,
                "change" => Dict(
                    "kind" => "resize_split",
                    "grid_id" => only(lmeta["splits"])["grid_id"],
                    "is_vertical" => true,
                    "index" => 1,
                    "share" => 0.72f0,
                ),
            ),
        ))
        m_split = copy(Makie.colorbuffer(mscr; update = true))
        @test m_split != m_before
        @test widths(ax_l.layoutobservables.computedbbox[])[1] > widths(ax_r.layoutobservables.computedbbox[])[1] * 1.5

        # Move the legend inside the right plot
        WgpuMakie._handle_viewer_event!(mscr, Dict(
            "op" => "editor_command",
            "command" => Dict(
                "cmd" => "change_layout",
                "undo_id" => 2,
                "change" => Dict(
                    "kind" => "move_block",
                    "block_id" => leg_block["block_id"],
                    "place" => Dict(
                        "at" => "inside",
                        "target_id" => UInt64(objectid(ax_r)),
                        "bbox_px" => Float32[600, 300, 80, 40],
                    ),
                ),
            ),
        ))
        lmeta2 = WgpuMakie._extract_layout_meta(mscr, fig_m)
        leg_block2 = only(filter(b -> b["kind"] == "legend", lmeta2["blocks"]))
        @test leg_block2["parent_id"] == UInt64(objectid(ax_r))

        # Brush selection event translates zero-based Rust vertex indices into 1-based Julia indices
        WgpuMakie._handle_viewer_event!(mscr, Dict(
            "op" => "brush_selection_changed",
            "axis_id" => UInt64(objectid(ax_l)),
            "rect" => [0.5, 1.0, 3.0, 5.0],
            "plot_indices" => Any[Any[UInt64(objectid(pl_s)), UInt32[0, 1]]],
        ))
        @test !isnothing(mscr.brush_selection[])
        @test mscr.brush_selection[].axis === ax_l
        @test mscr.brush_selection[].plots[1].second == [1, 2]

        # Legend click forwards pointer events and toggles series visibility cleanly
        lmeta_cur = WgpuMakie._extract_layout_meta(mscr, fig_m)
        leg_cur = only(filter(b -> b["kind"] == "legend", lmeta_cur["blocks"]))
        leg_cx = Float64(leg_cur["bbox_px"][1] + leg_cur["bbox_px"][3] * 0.5)
        leg_cy = Float64(leg_cur["bbox_px"][2] + leg_cur["bbox_px"][4] * 0.5)
        @test pl_s.visible[] == true
        for (knd, bmask) in (("move", 0), ("down", 1), ("up", 0))
            WgpuMakie._handle_viewer_event!(mscr, Dict(
                "op" => "pointer_event",
                "x" => leg_cx,
                "y" => leg_cy,
                "buttons" => bmask,
                "kind" => knd,
            ))
        end
        @test pl_s.visible[] == false
        for (knd, bmask) in (("down", 1), ("up", 0))
            WgpuMakie._handle_viewer_event!(mscr, Dict(
                "op" => "pointer_event",
                "x" => leg_cx,
                "y" => leg_cy,
                "buttons" => bmask,
                "kind" => knd,
            ))
        end
        @test pl_s.visible[] == true

        @test !hasfield(WgpuMakie.ScreenConfig, :show_editor)
        @test mscr.editor_visible[] == false
        WgpuMakie.set_editor!(fig_m, true)
        @test mscr.editor_visible[] == true
        WgpuMakie._handle_viewer_event!(mscr, Dict("op" => "editor_visibility_changed", "visible" => false))
        @test mscr.editor_visible[] == false

        # Zooming does not overwrite reset_limits
        orig_reset = copy(axis_meta(ax_l)["reset_limits"])
        ax_l.targetlimits[] = GeometryBasics.Rect2d(1.5, 2.5, 1.0, 2.0)
        zoomed_meta = axis_meta(ax_l)
        @test zoomed_meta["reset_limits"] ≈ orig_reset

        # wait(screen) unblocks when window_closed arrives
        wait_task = @async wait(mscr)
        yield()
        WgpuMakie._handle_viewer_event!(mscr, Dict("op" => "window_closed"))
        @test fetch(wait_task) === mscr

        close(mscr)
    end

    @testset "Camera interactions and decorations in AxisMeta" begin
        fig_i = Makie.Figure(size = (640, 480))
        ax_i = Makie.Axis(fig_i[1, 1])
        Makie.lines!(ax_i, 0.0:0.5:10.0, 0.0:0.5:10.0; color = :blue, linewidth = 12)
        scr_i = WgpuMakie.Screen(; visible = false)
        display(scr_i, fig_i.scene; figure = fig_i)

        # Decorations metadata reports Axis defaults and updates via set_axis_attr
        ameta = axis_meta(ax_i)
        @test ameta["decorations"]["xgridvisible"] == true
        @test ameta["decorations"]["xminorticksvisible"] == false
        @test ameta["decorations"]["topspinevisible"] == true
        WgpuMakie._handle_viewer_event!(scr_i, Dict(
            "op" => "editor_command",
            "command" => Dict(
                "cmd" => "set_axis_attr",
                "axis_id" => UInt64(objectid(ax_i)),
                "key" => "topspinevisible",
                "expr" => "false",
            ),
        ))
        @test ax_i.topspinevisible[] == false

        # Invalid log10 xscale rolls back axis scale, transform_func, and limits cleanly
        Makie.xlims!(ax_i, -1.0, 8.0)
        lims_before_log = ax_i.finallimits[]
        WgpuMakie._handle_viewer_event!(scr_i, Dict(
            "op" => "editor_command",
            "command" => Dict(
                "cmd" => "set_axis_attr",
                "axis_id" => UInt64(objectid(ax_i)),
                "key" => "xscale",
                "expr" => "log10",
            ),
        ))
        @test !isnothing(scr_i.last_editor_error)
        @test ax_i.xscale[] === identity
        @test ax_i.scene.transformation.transform_func[] == (identity, identity)
        @test ax_i.finallimits[] == lims_before_log

        close(scr_i)
    end

    @testset "A block lands where its preview shows it, and undo moves it back" begin
        fig_d = Makie.Figure(size = (900, 600))
        ax_d = Makie.Axis(fig_d[1, 1])
        Makie.lines!(ax_d, 1:5, 1:5; label = "a")
        ax_e = Makie.Axis(fig_d[1, 2])
        leg_d = Makie.Legend(fig_d[1, 3], ax_d)
        cb_d = Makie.Colorbar(fig_d[2, 1:2]; vertical = false, limits = (0, 1))
        scr_d = WgpuMakie.Screen(; visible = false)
        display(scr_d, fig_d.scene; figure = fig_d)
        id(blk) = UInt64(objectid(blk))
        boxes() = [WgpuMakie._block_bbox_px(blk) for blk in fig_d.content]
        command(; kw...) = WgpuMakie._handle_viewer_event!(scr_d, Dict(
            "op" => "editor_command",
            "command" => Dict{String, Any}(string(k) => v for (k, v) in kw),
        ))

        start = boxes()
        places = [
            (leg_d, Dict("at" => "edge", "side" => "right")),
            (cb_d, Dict("at" => "edge", "side" => "bottom")),
            (leg_d, Dict("at" => "inside", "target_id" => id(ax_e), "bbox_px" => Float32[600, 400, 60, 40])),
            (leg_d, Dict("at" => "beside", "side" => "top", "target_id" => id(ax_d))),
            (ax_d, Dict("at" => "swap", "target_id" => id(ax_e))),
            (ax_d, Dict("at" => "beside", "side" => "bottom", "target_id" => id(ax_e))),
            (cb_d, Dict("at" => "beside_all", "side" => "right")),
        ]
        for (undo_id, (blk, place)) in enumerate(places)
            change = Dict("kind" => "move_block", "block_id" => id(blk), "place" => place)
            preview = Dict(WgpuMakie._preview_boxes(scr_d, change))
            command(; cmd = "change_layout", undo_id, change)
            @test isnothing(scr_d.last_editor_error)
            @test all(b -> maximum(abs.(preview[id(b)] .- WgpuMakie._block_bbox_px(b))) < 2.0f0, fig_d.content)
            # Every row and column of the figure holds a block.
            spans = [c.span for c in fig_d.layout.content]
            @test all(row -> any(s -> row in s.rows, spans), 1:size(fig_d.layout)[1])
            @test all(col -> any(s -> col in s.cols, spans), 1:size(fig_d.layout)[2])
        end
        moved = boxes()
        foreach(undo_id -> command(; cmd = "restore_layout", undo_id), reverse(eachindex(places)))
        @test boxes() ≈ start
        foreach(undo_id -> command(; cmd = "restore_layout", undo_id), eachindex(places))
        @test boxes() ≈ moved
        close(scr_d)
    end

    @testset "Axis3 reset, child inspectability, and colormap names" begin
        fig3 = Makie.Figure(size = (700, 520))
        ax3 = Makie.Axis3(fig3[1, 1])
        xs = range(-2, 2; length = 12)
        surf = Makie.surface!(ax3, xs, xs, [sin(x) * cos(y) for x in xs, y in xs]; colormap = :plasma)
        msh = Makie.mesh!(ax3, GeometryBasics.Sphere(GeometryBasics.Point3f(0, 0, 1), 0.3f0); color = :steelblue)
        msc = Makie.meshscatter!(ax3, [GeometryBasics.Point3f(i * 0.3f0, 0, 0.5f0) for i in 1:4]; color = 1:4, colormap = :turbo)
        scr3 = WgpuMakie.Screen(; visible = false)
        display(scr3, fig3.scene; figure = fig3)

        # Child backdrop LineSegments inside ax3.blockscene inherit inspectable == false
        blockscene_plots = WgpuMakie.Batch()
        WgpuMakie._collect_scene_plots!(scr3, ax3.blockscene, ax3.blockscene.plots, blockscene_plots, Ref(Int32(0)))
        bs_msgs = WgpuMakie.messages(blockscene_plots)
        @test !isempty(bs_msgs)
        @test all(m -> !m["plot"]["inspectable"], bs_msgs)

        # Surface and MeshScatter report true colormap names, while layout reports Axis3 scene_id
        data_plots = WgpuMakie.Batch()
        WgpuMakie._collect_scene_plots!(scr3, ax3.scene, ax3.scene.plots, data_plots, Ref(Int32(0)))
        data_msgs = WgpuMakie.messages(data_plots)
        cmap_names = [m["plot"]["primitive"]["colormap"]["name"] for m in data_msgs if haskey(m["plot"]["primitive"], "colormap") && !isnothing(m["plot"]["primitive"]["colormap"])]
        @test ":plasma" in cmap_names
        @test ":turbo" in cmap_names
        meta3 = WgpuMakie._extract_layout_meta(scr3, fig3)
        ax3_blk = first(b for b in meta3["blocks"] if b["kind"] == "axis3")
        @test ax3_blk["scene_id"] == UInt64(objectid(ax3.scene))

        # Cmd+left-click resets Axis3 view angles and zoom
        orig_el = Float64(ax3.elevation[])
        orig_az = Float64(ax3.azimuth[])
        orig_zm = Float64(ax3.zoom_mult[])
        ax3.elevation[] = orig_el + 0.4
        ax3.azimuth[] = orig_az + 0.5
        ax3.zoom_mult[] = orig_zm * 1.4
        vp3 = Makie.viewport(ax3.scene)[]
        cx = Float64(minimum(vp3)[1] + 0.5 * widths(vp3)[1])
        cy = Float64(minimum(vp3)[2] + 0.5 * widths(vp3)[2])
        WgpuMakie._handle_viewer_event!(scr3, Dict(
            "op" => "pointer_event",
            "x" => cx,
            "y" => cy,
            "kind" => "down",
            "buttons" => 0x01,
            "modifiers" => 0x02,
        ))
        @test isapprox(Float64(ax3.elevation[]), orig_el; atol = 1e-6)
        @test isapprox(Float64(ax3.azimuth[]), orig_az; atol = 1e-6)
        @test isapprox(Float64(ax3.zoom_mult[]), orig_zm; atol = 1e-6)
        close(scr3)
    end

    # Send `scr` a scroll of `steps` over the middle of `ax`, as the viewer does, with `modifiers`.
    function scroll_over!(scr, ax, steps; modifiers = 0x00)
        x, y = Makie.center(Makie.viewport(ax.scene)[])
        WgpuMakie._handle_viewer_event!(scr, Dict{String, Any}(
            "op" => "pointer_event", "kind" => "scroll", "x" => x, "y" => y, "buttons" => 0x00,
            "modifiers" => modifiers, "scroll" => collect(Float64, steps)))
        return ax.targetlimits[]
    end
    key!(scr, name, pressed) = WgpuMakie._handle_viewer_event!(scr, Dict{String, Any}(
        "op" => "key_event", "key" => name, "pressed" => pressed, "modifiers" => 0x00, "text" => nothing))

    @testset "A scroll with x held zooms x alone on an axis made after display, as in the REPL" begin
        fig = Figure(size = (400, 300))
        scr = display(fig)
        ax = lines(fig[1, 1], 1:10, 1:10).axis
        # The update that the new plots start tells the viewer about the axis.
        t0 = time()
        while !haskey(scr.id_to_axis, UInt64(objectid(ax))) && time() - t0 < 5
            sleep(0.05)
        end
        @test haskey(scr.id_to_axis, UInt64(objectid(ax)))
        before = ax.targetlimits[]
        key!(scr, "x", true)
        after = scroll_over!(scr, ax, (0, 1))
        key!(scr, "x", false)
        @test widths(after)[1] < widths(before)[1]
        @test widths(after)[2] ≈ widths(before)[2]
        close(scr)
    end

    @testset "With scroll = :pan, a scroll moves the axis and Ctrl + scroll zooms" begin
        fig = Figure(size = (400, 300))
        ax = Axis(fig[1, 1])
        lines!(ax, 1:10, 1:10)
        scr = WgpuMakie.Screen(; visible = false, scroll = :pan)
        display(scr, fig.scene; figure = fig)
        @test ax.interactions[:scrollzoom][2] isa WgpuMakie.ScrollPan
        before = ax.targetlimits[]
        # A turn of the wheel away from the user moves the content down, so the limits go up.
        moved = scroll_over!(scr, ax, (0, 1))
        @test widths(moved) ≈ widths(before)
        @test minimum(moved)[2] > minimum(before)[2]
        @test minimum(moved)[1] ≈ minimum(before)[1]
        # A swipe to the right moves the content right, so the limits go left.
        key!(scr, "y", true)
        moved_again = scroll_over!(scr, ax, (1, 1))
        key!(scr, "y", false)
        @test minimum(moved_again)[2] > minimum(moved)[2]
        @test minimum(moved_again)[1] ≈ minimum(moved)[1]
        moved_left = scroll_over!(scr, ax, (1, 0))
        @test minimum(moved_left)[1] < minimum(moved_again)[1]
        zoomed = scroll_over!(scr, ax, (0, 1); modifiers = 0x02)
        @test widths(zoomed)[1] < widths(moved_left)[1]
        # Back to `:zoom`, the axis gets Makie's own zoom again.
        Makie.apply_screen_config!(scr, WgpuMakie.ScreenConfig(scr.config.title, false, scr.config.px_per_unit, scr.config.size, :zoom), fig.scene)
        @test ax.interactions[:scrollzoom][2] isa Makie.ScrollZoom
        close(scr)
    end

    @testset "Makie sees the keys pressed in the viewer" begin
        fig = Figure(size = (400, 300))
        scr = display(fig)
        typed = Char[]
        on(c -> push!(typed, c), events(fig).unicode_input)
        key(name, pressed; text = nothing, modifiers = 0x00) = WgpuMakie._handle_viewer_event!(scr, Dict{String, Any}(
            "op" => "key_event", "key" => name, "pressed" => pressed, "modifiers" => modifiers, "text" => text))
        key("x", true; text = "x")
        @test ispressed(fig.scene, Keyboard.x)
        @test events(fig).keyboardbutton[] == Makie.KeyEvent(Keyboard.x, Keyboard.press)
        key("x", true; text = "x")
        @test events(fig).keyboardbutton[].action == Keyboard.repeat
        key("x", false)
        @test !ispressed(fig.scene, Keyboard.x)
        key("Named(ArrowLeft)", true)
        @test ispressed(fig.scene, Keyboard.left)
        ## Ctrl + A is a command and types no letter.
        key("a", true; text = "a", modifiers = 0x02)
        @test ispressed(fig.scene, Keyboard.a)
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

        scr_z = WgpuMakie.Screen(; visible = false)
        display(scr_z, fig_z.scene; figure = fig_z)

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

    @testset "Grafico figure auto-promotion, legend click toggle, live theme, and command coalescing" begin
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
        fig_g = Grafico.figure(spec_g)
        scr_g = WgpuMakie.Screen(; visible = false)
        display(scr_g, fig_g.scene; figure = fig_g)

        snap_g = WgpuMakie._build_editor_snapshot(scr_g)
        @test snap_g["has_grafico"] == true
        @test WgpuMakie._editable_graphic(scr_g) !== nothing
        @test isnothing(scr_g.last_editor_error)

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

        function _click_screen!(scr, x::Float64, y::Float64)
            WgpuMakie._handle_viewer_event!(scr, Dict("op" => "pointer_event", "x" => x, "y" => y, "kind" => "move", "buttons" => 0x00, "modifiers" => 0x00))
            WgpuMakie._handle_viewer_event!(scr, Dict("op" => "pointer_event", "x" => x, "y" => y, "kind" => "down", "buttons" => 0x01, "modifiers" => 0x00))
            WgpuMakie._handle_viewer_event!(scr, Dict("op" => "pointer_event", "x" => x, "y" => y, "kind" => "up", "buttons" => 0x00, "modifiers" => 0x00))
        end

        _click_screen!(scr_g, cx, cy)
        hidden_plts = filter(p -> !Bool(p.visible[]), data_plts)
        shown_plts = filter(p -> Bool(p.visible[]), data_plts)
        @test length(hidden_plts) == 2
        @test count(p -> p isa Makie.Lines, hidden_plts) == 1
        @test count(p -> p isa Makie.Scatter, hidden_plts) == 1
        @test length(shown_plts) == 2
        @test count(p -> p isa Makie.Lines, shown_plts) == 1
        @test count(p -> p isa Makie.Scatter, shown_plts) == 1

        _click_screen!(scr_g, cx, cy)
        @test all(p -> Bool(p.visible[]), data_plts)

        # Working Style tab commands: legend show/hide and live theme
        WgpuMakie._handle_viewer_event!(scr_g, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_legend", "key" => "show", "expr" => "false"),
        ))
        @test isempty(filter(b -> b isa Makie.Legend, fig_g.content))

        WgpuMakie._handle_viewer_event!(scr_g, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_legend", "key" => "show", "expr" => "true"),
        ))
        @test length(filter(b -> b isa Makie.Legend, fig_g.content)) == 1

        WgpuMakie._handle_viewer_event!(scr_g, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => "dark", "key" => nothing, "expr" => nothing),
        ))
        @test isnothing(scr_g.last_editor_error)
        bg_dark = Makie.to_color(fig_g.scene.backgroundcolor[])
        @test Float64(Colors.red(bg_dark)) < 0.25
        ax_now = only(filter(b -> b isa Makie.Axis, fig_g.content))
        @test Float64(Colors.red(Makie.to_color(ax_now.xticklabelcolor[]))) > 0.35

        WgpuMakie._handle_viewer_event!(scr_g, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => "dark", "key" => "fontsize", "expr" => "20"),
        ))
        @test isnothing(scr_g.last_editor_error)
        @test ax_now.xlabelsize[] == 20
        @test only(filter(b -> b isa Makie.Legend, fig_g.content)).labelsize[] == 20

        WgpuMakie._handle_viewer_event!(scr_g, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => nothing, "key" => "fontsize", "expr" => nothing),
        ))
        @test isnothing(scr_g.last_editor_error)
        bg_reset = Makie.to_color(fig_g.scene.backgroundcolor[])
        @test Float64(Colors.red(bg_reset)) > 0.9
        @test Float64(Colors.red(Makie.to_color(ax_now.xticklabelcolor[]))) < 0.1
        @test ax_now.xlabelsize[] != 20
        close(scr_g)

        # Command queue coalescing in _enqueue_viewer_event!
        scr_q = WgpuMakie.Screen(; visible = false)
        for i in 1:25
            WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
                "op" => "editor_command",
                "command" => Dict("cmd" => "set_theme", "base" => nothing, "key" => "fontsize", "expr" => string(10 + i)),
            ))
        end
        @test length(scr_q.pending_events) == 1
        @test scr_q.pending_events[1]["command"]["expr"] == "35"

        WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "add_layer", "plottype_expr" => "Scatter"),
        ))
        for i in 1:3
            WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
                "op" => "editor_command",
                "command" => Dict("cmd" => "set_visual", "layer_id" => 1, "key" => "linewidth", "expr" => string(i)),
            ))
        end
        @test length(scr_q.pending_events) == 3
        @test scr_q.pending_events[end]["command"]["expr"] == "3"

        WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => nothing, "key" => "fontsize", "expr" => "40"),
        ))
        @test length(scr_q.pending_events) == 4

        # Pointer move coalescing in _enqueue_viewer_event!
        empty!(scr_q.pending_events)
        for i in 1:20
            WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
                "op" => "pointer_event",
                "x" => Float64(i),
                "y" => Float64(2i),
                "kind" => "move",
                "buttons" => 0x00,
                "modifiers" => 0x00,
            ))
        end
        @test length(scr_q.pending_events) == 1
        @test scr_q.pending_events[1]["x"] == 20.0
        WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
            "op" => "pointer_event",
            "x" => 20.0,
            "y" => 40.0,
            "kind" => "down",
            "buttons" => 0x01,
            "modifiers" => 0x00,
        ))
        for i in 1:5
            WgpuMakie._enqueue_viewer_event!(scr_q, Dict(
                "op" => "pointer_event",
                "x" => Float64(20 + i),
                "y" => 40.0,
                "kind" => "move",
                "buttons" => 0x01,
                "modifiers" => 0x00,
            ))
        end
        @test length(scr_q.pending_events) == 3
        @test scr_q.pending_events[3]["x"] == 25.0
        close(scr_q)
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
        fig_m = Grafico.figure(spec_m)
        scr_m = WgpuMakie.Screen(; visible = false)
        display(scr_m, fig_m.scene; figure = fig_m)


        for (value, col) in (":phase" => "phase", ":signal" => "signal", "binned(:series)" => "series", ":x" => "x")
            WgpuMakie._handle_viewer_event!(scr_m, Dict(
                "op" => "editor_command",
                "command" => Dict(
                    "cmd" => "set_mapping",
                    "layer_id" => nothing,
                    "role" => "x",
                    "value_expr" => value,
                    "label" => nothing,
                    "transform_expr" => nothing,
                ),
            ))
            @test isnothing(scr_m.last_editor_error)
            ax_cur = last(filter(b -> b isa Makie.Axis, fig_m.content))
            @test ax_cur.xlabel[] == col
        end

        buf = Makie.colorbuffer(scr_m)
        magenta_px = count(px -> red(px) > 0.8 && green(px) < 0.2 && blue(px) > 0.8, buf)
        @test magenta_px == 0
        @test count_non_white(buf) > 300

        # Additional edits should not leak scenes or plots in WgpuMakie's registries
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_legend", "key" => "position", "expr" => ":inside"),
        ))
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => "dark", "key" => nothing, "expr" => nothing),
        ))
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => "black", "key" => nothing, "expr" => nothing),
        ))
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => nothing, "key" => nothing, "expr" => nothing),
        ))
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_layer_visible", "layer_id" => 1, "visible" => false),
        ))
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_layer_visible", "layer_id" => 1, "visible" => true),
        ))
        @test isnothing(scr_m.last_editor_error)
        # Makie keeps the blocks that a new plot no longer uses, to reuse them; the same edits again
        # reuse them and add no scenes or plots to WgpuMakie's registries
        n_scenes_1, n_plots_1 = length(scr_m.id_to_scene), length(scr_m.id_to_plot)
        for (cmd, value) in (("set_theme", "dark"), ("set_theme", "black"), ("set_theme", nothing),
                ("set_layer_visible", false), ("set_layer_visible", true))
            command = cmd == "set_theme" ? Dict("cmd" => cmd, "base" => value, "key" => nothing, "expr" => nothing) :
                Dict("cmd" => cmd, "layer_id" => 1, "visible" => value)
            WgpuMakie._handle_viewer_event!(scr_m, Dict("op" => "editor_command", "command" => command))
        end
        @test length(scr_m.id_to_scene) <= n_scenes_1
        @test length(scr_m.id_to_plot) <= n_plots_1

        # Cross-kind color mapping switch preserves Scales(color=(; categories=...)) without error
        for value in (":signal", "binned(:series)")
            WgpuMakie._handle_viewer_event!(scr_m, Dict(
                "op" => "editor_command",
                "command" => Dict(
                    "cmd" => "set_mapping",
                    "layer_id" => nothing,
                    "role" => "color",
                    "value_expr" => value,
                    "label" => nothing,
                    "transform_expr" => nothing,
                ),
            ))
            @test isnothing(scr_m.last_editor_error)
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
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => "latexfonts", "key" => nothing, "expr" => nothing),
        ))
        @test isnothing(scr_m.last_editor_error)
        ltx_fonts = _collect_selected_fonts(fig_m.scene)
        @test !isempty(ltx_fonts) && all(f -> occursin("NewComputerModern", f), ltx_fonts)
        WgpuMakie._handle_viewer_event!(scr_m, Dict(
            "op" => "editor_command",
            "command" => Dict("cmd" => "set_theme", "base" => nothing, "key" => nothing, "expr" => nothing),
        ))
        reset_fonts = _collect_selected_fonts(fig_m.scene)
        @test !isempty(reset_fonts) && all(f -> occursin("TeX Gyre Heros", f), reset_fonts)

        # A legend moved inside and back to the right has no alignment left, and lands at its preview
        legend_m() = only(filter(b -> b isa Makie.Legend, fig_m.content))
        function move_legend(undo_id, place)
            WgpuMakie._extract_layout_meta(scr_m, fig_m)
            change = Dict("kind" => "move_block", "block_id" => UInt64(objectid(legend_m())), "place" => place)
            preview = Dict(WgpuMakie._preview_boxes(scr_m, change))[change["block_id"]]
            WgpuMakie._handle_viewer_event!(scr_m, Dict(
                "op" => "editor_command",
                "command" => Dict("cmd" => "change_layout", "undo_id" => undo_id, "change" => change),
            ))
            return preview
        end
        ax_id = UInt64(objectid(first(filter(b -> b isa Makie.Axis, fig_m.content))))
        move_legend(1, Dict("at" => "inside", "target_id" => ax_id, "bbox_px" => Float32[300, 300, 60, 40]))
        @test haskey(Grafico.graphic(fig_m)[].theme.settings.Legend, :halign)
        preview_right = move_legend(2, Dict("at" => "beside_all", "side" => "right"))
        @test !haskey(Grafico.graphic(fig_m)[].theme.settings.Legend, :halign)
        @test !haskey(Grafico.graphic(fig_m)[].theme.settings.Legend, :valign)
        @test all(abs.(preview_right .- WgpuMakie._block_bbox_px(legend_m())) .< 6.0f0)

        WgpuMakie._apply_resize!(scr_m, 760, 520, 1.0)
        @test size(fig_m.scene) == (760, 520)

        close(scr_m)
    end

    # A window needs a screen: macOS, Windows, or a display server on Linux.
    if Sys.isapple() || Sys.iswindows() || haskey(ENV, "DISPLAY") || haskey(ENV, "WAYLAND_DISPLAY")
        @testset "display(fig) shows each new figure in the open window" begin
            first_fig = Figure()
            scatter(first_fig[1, 1], 1:10; color = :red, markersize = 30)
            display(first_fig; visible = true)
            first_screen = Makie.getscreen(first_fig.scene)
            viewer = first_screen.viewer
            is_red(c) = red(c) > 0.7 && green(c) < 0.3 && blue(c) < 0.3
            @test count(is_red, Makie.colorbuffer(first_screen)) > 0

            second_fig = Figure()
            lines(second_fig[1, 1], 1:10)
            display(second_fig; visible = true)
            second_screen = Makie.getscreen(second_fig.scene)
            @test second_screen.viewer === viewer
            @test isopen(second_screen)
            @test !isopen(first_screen)
            @test isnothing(Makie.getscreen(first_fig.scene))
            # The window draws the second figure alone.
            @test count(is_red, Makie.colorbuffer(second_screen)) == 0

            # A screen of its own opens a window of its own.
            own_screen = display(WgpuMakie.Screen(; visible = true), Figure())
            @test own_screen.viewer !== viewer
            @test isopen(second_screen)
            close(own_screen)

            # The first figure takes the window back.
            display(first_fig; visible = true)
            @test Makie.getscreen(first_fig.scene).viewer === viewer
            @test !isopen(second_screen)

            # Once the window is closed, the next figure opens a new one.
            close(Makie.getscreen(first_fig.scene))
            third_fig = Figure()
            display(third_fig; visible = true)
            third_screen = Makie.getscreen(third_fig.scene)
            @test isopen(third_screen) && third_screen.viewer !== viewer
            close(third_screen)
        end

        # macOS keeps the main thread while the user drags the edge of a window. The call to `uv_sleep`
        # keeps it here.
        Threads.nthreads(:default) + Threads.nthreads(:interactive) > 1 &&
            @testset "The figure follows the window while the user drags its edge" begin
                Base.Experimental.make_io_thread()
                fig = Figure(size = (400, 300))
                screen = display(WgpuMakie.Screen(; visible = true), fig)
                ## The window can send a size of its own, so the test looks at each size and not at the last.
                sizes_during_drag = []
                on(viewport -> WgpuMakie.MAIN_THREAD_HELD[] < Inf && push!(sizes_during_drag, Tuple(widths(viewport))), fig.scene.viewport)
                Sys.isapple() || errormonitor(Threads.@spawn WgpuMakie._answer_for_main!(screen.viewer))
                sleep(0.5)
                sender = Threads.@spawn begin
                    sleep(0.2)
                    WgpuMakie._enqueue_viewer_event!(screen, Dict{String, Any}(
                        "op" => "resize_event", "width" => 440, "height" => 320, "px_per_unit" => 1.0))
                    @ccall uv_async_send(screen.viewer.wake.handle::Ptr{Cvoid})::Cint
                end
                WgpuMakie._hold_main_thread(() -> @ccall gc_safe = true uv_sleep(1500::Cuint)::Cvoid)
                wait(sender)
                @test (440, 320) in sizes_during_drag
                close(screen)
            end
    end
end

# The WebAssembly viewer in a web page: its size and how fast a page shows a figure. The test
# argument "native" leaves it out, for a computer without the web viewer's build, such as CI.
"native" in ARGS || include("web.jl")

# The parts of the Rust viewer that only its own code uses: its messages, its editor in the window, and the queue of what its window
# reports. What a user gets from it is in `figures.jl`.

# What the viewer gets about the tooltips of a plot.
inspector_meta(plot) = (batch = WgpuMakie.Batch(); batch.messages = 1; map = WgpuMakie.open!(batch);
    WgpuMakie.inspector!(batch, plot); WgpuMakie.close!(batch, map); only(WgpuMakie.messages(batch))["inspector"])

# What the viewer gets about an axis.
axis_meta(ax) = (batch = WgpuMakie.Batch(); WgpuMakie.axis_message!(batch, ax); only(WgpuMakie.messages(batch))["axis"])

@testset "The parts of the Rust viewer" begin
    WgpuMakie.activate!(; viewer = :rust, visible = false, px_per_unit = 1)

    @testset "A figure without an editor shows how to get one" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1]; title = "Wind")
        Makie.colorbuffer(fig)
        screen = Makie.getscreen(fig.scene)
        WgpuMakie._handle_viewer_event!(screen, Dict("op" => "editor_command",
            "command" => Dict("cmd" => "set_axis_attr", "axis_id" => objectid(ax), "key" => "title", "expr" => "\"Rain\"")))
        @test ax.title[] == "Wind"
        close(screen)
    end

    @testset "Ctrl + A is a command and types no letter" begin
        fig = Figure(size = (400, 300))
        screen = display(fig)
        typed = Char[]
        on(character -> push!(typed, character), events(fig).unicode_input)
        WgpuMakie._handle_viewer_event!(screen, Dict{String, Any}("op" => "key_event", "key" => "a", "pressed" => true, "modifiers" => 0x02, "text" => "a"))
        @test ispressed(fig.scene, Keyboard.a)
        @test isempty(typed)
        close(screen)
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

    @testset "The viewer reads large arrays where Julia keeps them, until it stops drawing them" begin
        WgpuMakie.activate!(; visible = false)
        ## The viewer lets go of the arrays of earlier figures a little later.
        before = -1
        while before != WgpuMakie.shared_bytes()
            before = WgpuMakie.shared_bytes()
            sleep(0.5)
        end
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

    @testset "The window reports a selection, its editor and that it closed" begin
        fig_m = Figure(size = (800, 480))
        ax_l = Axis(fig_m[1, 1])
        pl_s = scatter!(ax_l, [1.0, 2.0, 5.0, 6.0], [2.0, 4.0, 8.0, 9.0])
        Grafico.editor(fig_m)
        mscr = display(WgpuMakie.Screen(; visible = false), fig_m)

        # Brush selection event translates zero-based Rust vertex indices into 1-based Julia indices
        WgpuMakie._handle_viewer_event!(mscr, Dict(
            "op" => "brush_selection_changed",
            "axis_id" => UInt64(objectid(ax_l)),
            "rect" => [0.5, 1.0, 3.0, 5.0],
            "plot_indices" => Any[Any[UInt64(objectid(pl_s)), UInt32[0, 1]]],
        ))
        @test !isnothing(Grafico.editor(fig_m).brush_selection[])
        @test Grafico.editor(fig_m).brush_selection[].axis === ax_l
        @test Grafico.editor(fig_m).brush_selection[].plots[1].second == [1, 2]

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

    @testset "The messages describe the tooltip, the axis and the colormaps" begin
        spec = @plot data((x = 1:6, y = (1:6) .^ 2, grp = repeat(["odd", "even"], 3))) * mapping(:x => "X val", :y => "Y val"; color = binned(:grp)) begin
            visual(Scatter; markersize = 10)
            Inspector(:color; title = "Run 1")
        end
        fig = Figure(spec)
        ax_i = first(block for block in fig.content if block isa Axis)
        leaf(plot) = isempty(plot.plots) || plot isa Scatter ? plot : leaf(first(plot.plots))
        meta = inspector_meta(leaf(first(ax_i.scene.plots)))
        @test (meta["label"], meta["xlabel"], meta["ylabel"]) == ("Run 1", "X val", "Y val")
        @test !isempty(meta["fields"])

        # Decorations metadata reports Axis defaults
        ax_i = Axis(Figure()[1, 1])
        ameta = axis_meta(ax_i)
        @test ameta["decorations"]["xgridvisible"] == true
        @test ameta["decorations"]["xminorticksvisible"] == false
        @test ameta["decorations"]["topspinevisible"] == true

        fig3 = Figure(size = (700, 520))
        ax3 = Axis3(fig3[1, 1])
        surface!(ax3, 1:12, 1:12, rand(12, 12); colormap = :plasma)
        meshscatter!(ax3, rand(Point3f, 4); color = 1:4, colormap = :turbo)
        scr3 = display(WgpuMakie.Screen(; visible = false), fig3)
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
        close(scr3)
    end

    @testset "Edits and moves of the pointer that wait become one" begin
        # Command queue coalescing in _enqueue_viewer_event!
        fig_q = Figure()
        Grafico.editor(fig_q)
        scr_q = WgpuMakie.Screen(; visible = false)
        scr_q.figure = fig_q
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

    @testset "The viewer resizes the figure" begin
        fig = Figure(size = (400, 300))
        screen = display(WgpuMakie.Screen(; visible = false), fig)
        WgpuMakie._apply_resize!(screen, 760, 520, 1.0)
        @test size(fig.scene) == (760, 520)
        close(screen)
    end

    # A window needs a screen: macOS, Windows, or a display server on Linux.
    if Sys.isapple() || Sys.iswindows() || haskey(ENV, "DISPLAY") || haskey(ENV, "WAYLAND_DISPLAY")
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

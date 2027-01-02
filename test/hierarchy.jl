@testset "Ten points need no selection buffers" begin
    fig, scene = pixels_scene()
    points = [Point2f(8i, 30) for i in 1:10]
    lines!(scene, points)
    scatter!(scene, points)
    viewer = OpenViewer(fig, 0)
    draw!(viewer, fig)
    plots = filter(p -> p.exists, collect(ViewerCore.core_of(viewer.core).states[1].plots))
    @test length(plots) == 2
    @test all(p -> p.way == ViewerCore.ALL_PIECES && p.selection.count == 0, plots)
end

@testset "Line bounds follow positions, independently of the view and style" begin
    fig, scene = pixels_scene()
    points = [Point2f(x, 50 + 10sin(x)) for x in range(0, 100; length = 30_000)]
    line = lines!(scene, points; color = :red)
    description, viewer = Description(), ViewerCore.Viewer()
    function builds_bounds()
        ViewerCore.read!(viewer, copy(describe!(description, fig)))
        words = ViewerCore.draw!(viewer, 100, 100, 1.0f0).words
        plot = only(ViewerCore.core_of(viewer).states[1].plots)
        at = 1
        while at <= length(words)
            words[at] == UInt32(ViewerCore.DISPATCH) && words[at + 3] == plot.selection.block_group && return true
            at += 2 + words[at + 1]
        end
        return false
    end
    @test builds_bounds()
    @test !builds_bounds()
    line.color = :blue
    @test !builds_bounds()
    translate!(line, 1, 0, 0)
    @test !builds_bounds()
    line[1] = reverse(points)
    @test builds_bounds()
    ViewerCore.drop_frame!(viewer, true)
    @test builds_bounds()
    close(viewer)
    WgpuMakie.forget!(description)
end

@testset "Limits of a large line include the segments between boxes" begin
    fig, scene = pixels_scene()
    points = [Point2f(i, i) for i in 1:30_000]
    line = lines!(scene, points)
    viewer = TestViewer(fig)
    draw!(viewer, fig)
    limits(a, b) = Desktop.find_limits(viewer.figure, 1, a, b)
    @test limits(1, 30_000) == (1, 1, 30_000, 30_000)
    @test limits(1024.25, 1024.75) == (1024.25, 1024.25, 1024.75, 1024.75)
    @test limits(29_999, 30_001) == (29_999, 29_999, 30_000, 30_000)
    @test limits(-20, -1) == (Inf, Inf, -Inf, -Inf)
    ## A gap at the boundary breaks that segment. An isolated point is not a segment either.
    broken = copy(points)
    broken[1025:1027] = [Point2f(NaN), Point2f(1026, -50), Point2f(NaN)]
    line[1] = broken
    draw!(viewer, fig)
    @test limits(1024.25, 1027.75) == (Inf, Inf, -Inf, -Inf)
    @test limits(1, 30_000) == (1, 1, 30_000, 30_000)
end

@testset "A transparent neighbour leaves the opaque line's selection intact" begin
    fig, scene = pixels_scene()
    lines!(scene, [Point2f(x, 25 + sin(x)) for x in range(0, 100; length = 30_000)])
    viewer = OpenViewer(fig, 0)
    before = draw!(viewer, fig)
    retained = only(count_drawn(viewer))
    @test 0 < first(retained) < 30_000
    lines!(scene, [Point2f(0, 70), Point2f(100, 70)]; color = (:blue, 0.4), linewidth = 5)
    after = draw!(viewer, fig)
    @test only(count_drawn(viewer)) == retained
    @test before[:, 51:end] == after[:, 51:end]
    @test before[:, 1:50] != after[:, 1:50]
end

@testset "Only nearby pans can reuse the last line selection" begin
    fig = Figure(size = (400, 200))
    ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
    hidedecorations!(ax)
    points = [Point2f(x, 0.5 + 0.3sin(20x)) for x in range(-1, 2; length = 30_000)]
    line = lines!(ax, points; linewidth = 2)
    viewer = OpenViewer(fig, 0)
    function selects(x, width = 1)
        xlims!(ax, x, x + width)
        draw!(viewer, fig)
        plot = only(p for p in ViewerCore.core_of(viewer.core).states[1].plots if p.exists && p.way == ViewerCore.WITH_FEWER_POINTS)
        return plot.selection.line_view
    end
    original = selects(0)
    @test selects(1 / 128) == original
    ## Each step fits, but the accumulated movement requires another selection.
    for step in 2:16
        selects(step / 128)
    end
    moved = selects(16 / 128)
    @test moved != original
    @test selects(16 / 128, 0.5) != moved
    line[1] = reverse(points)
    selects(0)
    @test draw!(viewer, fig) == draw!(OpenViewer(fig, 0), fig)
end

@testset "A camera change brings a cached marker block into view" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    fig = Figure(size = (200, 200))
    ax = LScene(fig[1, 1]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; center = false)))
    scatter!(ax, [fill(Point3f(-20, 0, 0), 1024); fill(Point3f(20, 0, 0), 1024)];
        color = [fill(:red, 1024); fill(:blue, 1024)], markersize = 10)
    direct, parts = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 1024; aaa = false)
    for x in (-20, 20, -20)
        update_cam!(ax.scene, Vec3f(x, -2, 2), Vec3f(x, 0, 0))
        expected = draw!(direct, fig)
        @test expected[100, 100][1:3] == (x < 0 ? (255, 0, 0) : (0, 0, 255))
        @test draw!(parts, fig) == expected
        @test only(count_drawn(parts))[1] in 1:1024
    end
end

@testset "Skip only stretches that cannot cross the viewport" begin
    fig = Figure(size = (400, 400))
    scene = Scene(fig.scene; viewport = Rect2i(0, 0, 400, 400), camera = campixel!)
    group(x, y, n = 1024) = fill(Point2f(x, y), n)
    left, right = group(-80, 200), group(480, 200)
    corner, top = group(-80, 480), group(200, 480)
    line = lines!(scene, [left; right]; color = :red, linewidth = 3)
    direct, parts = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 16)
    function check(points)
        line[1] = points
        expected = draw!(direct, fig)
        @test draw!(parts, fig) == expected
        return only(count_drawn(parts))[1]
    end
    ## A segment with both endpoints outside may still cross the entire picture.
    @test check([left; left; right; right]) == 4
    ## Going around a corner must not introduce a diagonal across the view.
    check([left; corner; corner; top])
    ## A partial tail and many groups on one side contribute no points.
    @test check([left; left; left; group(-80, 200, 17)]) == 0
    @test check([left; left; left; group(480, 200, 17)]) == 4
    ## A missing ordinate offscreen still breaks the stroke.
    check([left; group(-80, NaN); right; right])
    check([left; left; group(NaN, NaN); right])
    ## Leave the padded view, then come back. Previously visible bits must be cleared.
    line[1] = [left; left; right; right]
    for (shift, n) in ((0, 4), (600, 0), (-600, 0), (0, 4))
        translate!(line, shift, 0, 0)
        @test draw!(parts, fig) == draw!(direct, fig)
        @test only(count_drawn(parts))[1] == n
    end
    ## Widening a line can bring its edge into view without changing any points.
    @test check([group(-80, 470); group(480, 470)]) == 0
    line.linewidth = 150
    @test draw!(parts, fig) == draw!(direct, fig)
    @test only(count_drawn(parts))[1] > 0
end

@testset "Boxes contain every marker and both ends of a segment" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    fig, scene = pixels_scene()
    points(x) = [fill(Point2f(x, 50), 1024); fill(Point2f(150, 25), 1024); [Point2f(10, 90)]]
    plot = scatter!(scene, points(-40); color = :red, markersize = 8)
    direct, parts = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 1024; aaa = false)
    for change! in (nothing, () -> (plot.markersize = 100), () -> (plot[1] = points(50)), () -> (plot.markersize = 8), () -> (plot[1] = points(-40)))
        isnothing(change!) || change!()
        expected = draw!(direct, fig)
        @test draw!(parts, fig) == expected
        @test draw!(parts, fig) == expected
        @test only(p for p in ViewerCore.core_of(parts.core).states[1].plots if p.exists).selection.block_key != 0
    end
    ## A transformed marker falls back to individual tests. Positions can change during that time.
    plot.transform_marker = true
    plot[1] = points(50)
    @test draw!(parts, fig) == draw!(direct, fig)
    plot.transform_marker = false
    @test draw!(parts, fig) == draw!(direct, fig)
    @test draw!(parts, fig) == draw!(direct, fig)

    fig = Figure(size = (200, 200))
    ax = LScene(fig[1, 1]; show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; center = false)))
    ## The only visible segment is the last of the first group. Its second endpoint starts the next group.
    lines!(ax, [fill(Point3f(-30, 0, 0), 1024); [Point3f(30, 0, 0), Point3f(31, 0, 1)]]; color = :black, linewidth = 5)
    update_cam!(ax.scene, Vec3f(0, -2, 2), Vec3f(0))
    direct, parts = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 1024; aaa = false)
    expected = draw!(direct, fig)
    @test is_color(expected[100, 100], :black)
    for _ in 1:3
        @test draw!(parts, fig) == expected
        @test first(count_drawn(parts))[1] > 0
    end
end

@testset "Scatter capacity reuse clears bounds and keeps counts bounded across frames" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    fig, scene = pixels_scene()
    off_then_on(n) = [fill(Point2f(-40, 50), n - 1000); fill(Point2f(50, 50), 1000)]
    onscreen(n) = [fill(Point2f(25, 50), 1024); fill(Point2f(75, 50), n - 1024)]
    plot = scatter!(scene, off_then_on(2500); color = :red, markersize = 12)
    parts = OpenViewer(fig, 1024; aaa = false)
    draw!(parts, fig)
    ## Shrink within capacity (2500 -> 2000): old offscreen box for group 0 must be cleared.
    plot[1] = onscreen(2000)
    expected = draw!(OpenViewer(fig, typemax(Int); aaa = false), fig)
    fresh = draw!(OpenViewer(fig, 1024; aaa = false), fig)
    @test draw!(parts, fig) == fresh == expected
    @test is_color(expected[25, 50], :red) && is_color(expected[75, 50], :red)
    ## Repeated frames with capacity > count must not inflate `lists.wgsl` instance counts.
    for _ in 1:4
        @test draw!(parts, fig) == expected
        @test only(count_drawn(parts))[1] <= 2000
    end
    ## Geometric growth (2000 -> 3000 allocates capacity 5000 > count 3000).
    plot[1] = onscreen(3000)
    expected = draw!(OpenViewer(fig, typemax(Int); aaa = false), fig)
    for _ in 1:4
        @test draw!(parts, fig) == expected
        @test only(count_drawn(parts))[1] <= 3000
    end
    ## Starting without own boxes (`transform_marker = true`) and enabling them must reallocate `blocks`.
    fig2, scene2 = pixels_scene()
    plot2 = scatter!(scene2, onscreen(2000); color = :blue, markersize = 10, transform_marker = true)
    parts2 = OpenViewer(fig2, 1024; aaa = false)
    draw!(parts2, fig2)
    plot2.transform_marker = false
    @test draw!(parts2, fig2) == draw!(OpenViewer(fig2, typemax(Int); aaa = false), fig2)
end

@testset "A million opaque line segments in a plane stay in each frame, whatever smooths their edges" begin
    fig, scene = pixels_scene()
    starts = [Point2f(mod(37i, 100), mod(i, 97)) for i in 1:(ViewerCore.LARGE_IN_SPACE + 1000)]
    linesegments!(scene, [point + Point2f(3k, 2k) for point in starts for k in 0:1]; color = :red)
    for aaa in (true, false)
        viewer = OpenViewer(fig, 0; aaa)
        first_frame = draw!(viewer, fig)
        @test count_color(first_frame, :red) > 9000
        @test draw!(viewer, fig) == first_frame
    end
end

@testset "Streaming line entering dense mode reallocates Wave 1 storage" begin
    ## Without `ftbc`, a line with `aaa` is drawn whole, from its oldest segment on.
    fig, scene = pixels_scene()
    zigzag(n) = [Point2f(20 + 60 * isodd(i), 20 + 60 * isodd(i ÷ 2)) for i in 1:n]
    line = lines!(scene, zigzag(40_000); color = :black, linewidth = 1)
    parts = OpenViewer(fig, 0; ftbc = true)
    draw!(parts, fig)
    line[1] = zigzag(50_000)
    draw!(parts, fig)
    ## Capacity is now 80k while still sparse; growing to 70k enters dense mode inside that capacity.
    line[1] = zigzag(70_000)
    seen = draw!(parts, fig)
    plot = only(p for p in ViewerCore.core_of(parts.core).states[1].plots if p.exists)
    @test (plot.selection.layout & ViewerCore.LAYOUT_DENSE) != 0
    wave1 = only(show_buffer(parts, p -> p.selection.lists[2], 1, "fn color(x: u32) -> vec4f { return unpack4x8unorm(select(0u, numbers[x], x < arrayLength(&numbers))); }"))
    @test (wave1[1] & 0x80000000) == 0 && wave1[1] > 2
    @test seen == draw!(OpenViewer(fig, 0; ftbc = true), fig)
end

@testset "Dense line Wave 1 overflow uses zero firstInstance and draws all segments" begin
    count = 1_350_000
    w0 = 170_000
    rem_pts = count - w0
    pts = Vector{Point2f}(undef, count)
    pts[1] = Point2f(10, 10)
    pts[2] = Point2f(90, 10)
    for i in 3:rem_pts
        pts[i] = Point2f(10 + 80 * isodd(i), 25 + 65 * isodd(i ÷ 2))
    end
    for i in (rem_pts + 1):count
        pts[i] = Point2f(120 + 65 * isodd(i), 25 + 65 * isodd(i ÷ 2))
    end
    for (name, smoothing) in ("2D soft" => (; ftbc = true), "hard edges" => (; aaa = false, gbaa = false, fxaa = false))
        @testset "$name" begin
            fig = Figure(size = (200, 100))
            scene = Scene(fig.scene; viewport = Rect2i(0, 0, 200, 100), camera = campixel!)
            lines!(scene, pts; color = :black, linewidth = 3)
            parts = OpenViewer(fig, 0; smoothing...)
            seen = draw!(parts, fig)
            wave1 = only(show_buffer(parts, p -> p.selection.lists[2], 1, "fn color(x: u32) -> vec4f { return unpack4x8unorm(select(0u, numbers[x], x < arrayLength(&numbers))); }"))
            draws = only(show_buffer(parts, p -> p.selection.draws, ViewerCore.DRAW_WORDS, "fn color(x: u32) -> vec4f { return unpack4x8unorm(select(0u, numbers[x], x < arrayLength(&numbers))); }"))
            @test (wave1[1] & 0x80000000) != 0
            @test draws[8] == 0 && draws[13] == 0 && draws[18] == 0
            ## Oldest segment (y = 10 -> screen y = 90) and Wave 0 region (x in 120..185) are both drawn.
            @test any(y -> !is_color(seen[50, y], :white), 88:93)
            @test any(x -> !is_color(seen[x, 50], :white), 120:185)
        end
    end
end

@testset "Projection changes recheck selection layout for data-space markers" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    @testset "standard IN_PARTS" begin
        fig = Figure(size = (200, 200))
        ax = LScene(fig[1, 1]; show_axis = false)
        controls = cameracontrols(ax.scene)
        controls.settings.projectiontype[] = Makie.Orthographic
        scatter!(ax, [fill(Point3f(-1, 0, 0), 1024); fill(Point3f(1, 0, 0), 1024)];
            color = [fill(:red, 1024); fill(:blue, 1024)], markersize = 0.4, markerspace = :data, rotation = 0.0)
        update_cam!(ax.scene, Vec3f(0, -2, 3), Vec3f(0, 0, 0))
        direct, parts = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 1024; aaa = false)
        plot_of(v) = only(p for p in ViewerCore.core_of(v.core).states[1].plots if p.exists)

        expected = draw!(direct, fig)
        seen = draw!(parts, fig)
        @test seen == expected
        @test plot_of(parts).way == ViewerCore.IN_PARTS && !plot_of(parts).has_layers
        @test (plot_of(parts).selection.layout & ViewerCore.LAYOUT_BOXES) != 0
        @test any(p -> !is_color(p, :white), seen)

        for (projection, wants_boxes) in ((Makie.Perspective, false), (Makie.Orthographic, true))
            controls.settings.projectiontype[] = projection
            update_cam!(ax.scene)
            expected = draw!(direct, fig)
            for _ in 1:2
                @test draw!(parts, fig) == expected
                @test plot_of(parts).way == ViewerCore.IN_PARTS && !plot_of(parts).has_layers
                @test ((plot_of(parts).selection.layout & ViewerCore.LAYOUT_BOXES) != 0) == wants_boxes
            end
        end
    end

    @testset "nearest-marker IN_PARTS" begin
        fig = Figure(size = (200, 200))
        ax = LScene(fig[1, 1]; show_axis = false)
        controls = cameracontrols(ax.scene)
        controls.settings.projectiontype[] = Makie.Orthographic
        scatter!(ax, [fill(Point3f(-1, 0, 0), 125_000); fill(Point3f(1, 0, 0), 125_000)];
            color = :red, marker = :circle, markersize = 0.2, markerspace = :data, rotation = 0.0)
        update_cam!(ax.scene, Vec3f(0, -2, 3), Vec3f(0, 0, 0))
        parts = OpenViewer(fig, 0; aaa = false)
        plot_of(v) = only(p for p in ViewerCore.core_of(v.core).states[1].plots if p.exists)

        for (projection, wants_boxes) in ((Makie.Orthographic, true), (Makie.Perspective, false), (Makie.Orthographic, true))
            controls.settings.projectiontype[] = projection
            update_cam!(ax.scene)
            seen = draw!(parts, fig)
            fresh = OpenViewer(fig, 0; aaa = false)
            @test seen == draw!(fresh, fig)
            @test plot_of(parts).way == ViewerCore.IN_PARTS && plot_of(parts).keeps_nearest && !plot_of(parts).has_layers
            @test ((plot_of(parts).selection.layout & ViewerCore.LAYOUT_BOXES) != 0) == wants_boxes
            @test any(p -> is_color(p, :red), seen)
            Desktop.close(fresh.figure)
        end
        Desktop.close(parts.figure)
    end
end

@testset "Scatter scheduling forgets departed blocks across disjoint views" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    fig = Figure(size = (240, 180))
    ax = Axis(fig[1, 1]; limits = (1, 500, -2, 2))
    hidedecorations!(ax)
    points = [Point2f(i, sin(i)) for i in 1:65_536]
    plot = scatter!(ax, points; color = :red, marker = :rect, markersize = 6)
    direct, scheduled = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 1024; aaa = false)
    schedule() = only(show_buffer(scheduled, p -> p.selection.lists[2], 6,
        "fn color(x: u32) -> vec4f { return unpack4x8unorm(numbers[x]); }"))

    for (lo, hi, narrow) in ((1, 500, true), (50_000, 50_500, true), (70_000, 70_500, true),
            (1, 65_536, false), (500, 1000, true))
        xlims!(ax, lo, hi)
        expected = draw!(direct, fig)
        @test draw!(scheduled, fig) == expected
        @test draw!(scheduled, fig) == expected
        # The first cull can only measure bounds. Retire that full-range dispatch once bounds exist.
        @test draw!(scheduled, fig) == expected
        span = schedule()
        @test narrow ? span[1] <= 2 : span[1] == 64
        lo > 65_536 && @test span[1] == 0 && only(count_drawn(scheduled)) == (0, 0)
    end
    plot[1] = points[1:30_000]
    xlims!(ax, 1, 30_000)
    @test draw!(scheduled, fig) == draw!(direct, fig)
    @test schedule()[1] == 30

    ## `draw_numbers!` and `find_limits!` call `prepare!` without `test_pieces!`; they must not retire `schedule[4..5]`.
    for (name, query!) in (
        "draw_numbers!" => () -> Desktop.run!(scheduled.figure, scheduled.picture,
            ViewerCore.draw_numbers!(scheduled.core, scheduled.picture.width, scheduled.picture.height, 1.0f0, (10, 10, 20, 20)).words),
        "find_limits!" => () -> begin
            core = ViewerCore.core_of(scheduled.core)
            list = ViewerCore.find_limits!(core, 1, 1, 20_000.0f0, 20_500.0f0, scheduled.picture.width, scheduled.picture.height, 1.0f0, (0.0f0, 0.0f0))
            Desktop.run!(scheduled.figure, scheduled.picture, [list[i] for i in 1:length(list)])
        end,
    )
        @testset "$name preserves pending schedule range" begin
            xlims!(ax, 1, 500)
            for _ in 1:3; draw!(scheduled, fig); end
            xlims!(ax, 20_000, 20_500)
            Desktop.run!(scheduled.figure, scheduled.picture,
                ViewerCore.read!(scheduled.core, copy(describe!(scheduled.description, fig))).words, scheduled.description.new_arrays)
            query!()
            draw!(scheduled, fig)
            draw!(scheduled, fig)
            xlims!(ax, 1, 500)
            expected = draw!(direct, fig)
            @test draw!(scheduled, fig) == expected
            @test only(count_drawn(scheduled))[1] > 0
        end
    end
end

@testset "Scheduled FINDS keeps group_action in uniform control flow" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    fig = Figure(size = (200, 200))
    ax = Axis(fig[1, 1]; limits = (1, 1000, -2, 2))
    hidedecorations!(ax)
    points = [Point2f(i, sin(i)) for i in 1:250_000]
    scatter!(ax, points; color = :red, markersize = 6)
    parts = OpenViewer(fig, 1024; aaa = false)
    for (lo, hi) in ((1, 1000), (1, 250_000))
        xlims!(ax, lo, hi)
        seen = draw!(parts, fig)
        fresh = OpenViewer(fig, 1024; aaa = false)
        @test seen == draw!(fresh, fig)
        @test any(p -> !is_color(p, :white), seen)
        Desktop.close(fresh.figure)
    end
    core = ViewerCore.core_of(parts.core)
    plot = only(p for p in core.states[1].plots if p.exists && p.way == ViewerCore.IN_PARTS)
    @test plot.keeps_nearest && ViewerCore.is_scheduled(plot.selection)
    kind = ViewerCore.KINDS[plot.kind]
    base = ViewerCore.find_features(core, plot, ViewerCore.test_features(core, plot, ViewerCore.features_of(core, plot)))
    for extra in (ViewerCore.Features(0), ViewerCore.SECOND)
        features = base | extra
        ViewerCore.describe_shader!(core, plot, kind, features, false)
        ViewerCore.shader_text!(empty!(core.shader), kind, kind.shader, core.sources, features, false, plot.painter.text)
        wgsl = String(UInt8[core.shader[i] for i in 1:length(core.shader)])
        m = match(r"fn (\w+)\([^)]*\)[^{]*\{(?:(?!\bfn ).)*workgroupUniformLoad", wgsl)
        @test m !== nothing
        main_body = split(wgsl, "@compute @workgroup_size(64)fn main(")[2]
        before_call = split(main_body, "$(m.captures[1])(")[1]
        @test !occursin("return", before_call)
    end
    Desktop.close(parts.figure)
end

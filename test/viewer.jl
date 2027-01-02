# The viewer draws figures from their description: `describe!` writes it, and the viewer's library, which `Desktop` calls, reads it
# and draws. The stress plots compare more pictures: see test/stress/README.md.
using Test
using WgpuMakie
using WgpuMakie: Description, describe!, Desktop
include("core.jl")

@isdefined(DEVICE) || (const DEVICE = Desktop.device())
include("open_viewer.jl")

# A viewer that lives through the changes of a figure.
struct TestViewer
    description::Description
    figure::Desktop.Figure
    picture::Desktop.Picture
end
function TestViewer(fig; px = 1, smoothing...)
    picture = Desktop.Picture(DEVICE, (px .* size(fig.scene))...)
    return TestViewer(Description(; smoothing...), Desktop.Figure(DEVICE, picture), picture)
end

# The picture of `fig`, and how many bytes the viewer got for it. `picture[x, y]` counts from the left and the top.
function draw!(viewer::TestViewer, fig; px = 1)
    bytes = copy(describe!(viewer.description, fig))
    Desktop.tell!(viewer.figure, bytes, viewer.description.new_arrays)
    Desktop.draw!(viewer.figure, viewer.picture, px)
    ## The opacity of a frame shows nowhere, and only tells `smooth.wgsl` which edges are soft already.
    colors = map(((r, g, b, _),) -> (r, g, b, 0xff), Desktop.pixels(viewer.picture))
    return (; picture = colors, bytes = length(bytes) + sum(Desktop.count_bytes, values(viewer.description.new_arrays); init = 0))
end
picture(fig; px = 1, smoothing...) = draw!(TestViewer(fig; px, smoothing...), fig; px).picture

rgb(color) = round.(Int, 255 .* (Makie.red(color), Makie.green(color), Makie.blue(color)))
is_color(pixel, color) = maximum(abs.(Int.(pixel[1:3]) .- rgb(Makie.to_color(color)))) <= 3
count_color(picture, color) = count(pixel -> is_color(pixel, color), picture)

# A scene of 100 x 100 whose plots are in pixels from its lower left corner.
function pixels_scene()
    fig = Figure(size = (100, 100))
    return fig, Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = campixel!)
end

@testset "The viewer draws figures" begin
    @testset "Each kind of plot shows its colors where its data is" begin
        fig, scene = pixels_scene()
        lines!(scene, [10, 90], [90, 90]; color = :red, linewidth = 6)
        linesegments!(scene, [10, 30, 60, 90], [80, 80, 80, 80]; color = [:blue, :blue, :lime, :lime], linewidth = 6)
        scatter!(scene, [20, 50, 80], [60, 60, 60]; color = [1, 2, 3], colormap = [:red, :lime, :blue], markersize = 16, marker = :circle)
        scatter!(scene, [20], [40]; color = :magenta, markersize = 16, marker = :rect, strokewidth = 3, strokecolor = :black)
        poly!(scene, Point2f[(40, 30), (60, 30), (60, 50), (40, 50)]; color = :cyan)
        heatmap!(scene, 0:10:20, 0:10:20, [1 2; 3 4]; colormap = [:red, :lime, :blue, :yellow])
        image!(scene, 40 .. 60, 0 .. 20, Makie.to_color.([:red :lime; :blue :yellow]); interpolate = false)
        seen = picture(fig)
        @test is_color(seen[50, 10], :red) && is_color(seen[20, 20], :blue) && is_color(seen[75, 20], :lime)
        @test is_color(seen[45, 20], :white)
        @test is_color(seen[20, 40], :red) && is_color(seen[50, 40], :lime) && is_color(seen[80, 40], :blue)
        ## The corner of a circle's rectangle is empty.
        @test is_color(seen[14, 34], :white)
        @test is_color(seen[20, 60], :magenta) && is_color(seen[20, 60 - 6], :black)
        @test is_color(seen[50, 60], :cyan)
        @test all(is_color(seen[x, y], c) for (x, y, c) in ((5, 95, :red), (15, 95, :blue), (5, 85, :lime), (15, 85, :yellow)))
        @test all(is_color(seen[x, y], c) for (x, y, c) in ((45, 95, :red), (55, 95, :blue), (45, 85, :lime), (55, 85, :yellow)))
    end

    @testset "Markers that overlap show no background between them" begin
        for heights in ((0, 1), (1, 0)), (marker, color) in ((:rect, [:red, :blue]), (:rect, [1, 2]), (:cross, [:red, :blue]))
            fig, scene = pixels_scene()
            places = [Point3f(50.3, 50.3, heights[1]), Point3f(50, 50, heights[2])]
            scatter!(scene, places; color, colormap = [:red, :blue], markersize = [10, 40], marker)
            seen = picture(fig)
            ## Makie draws `:rect` with 0.63 of the size. The bars of the cross are a third as wide as it is.
            inner = marker == :rect ? (39:62) : (47:54)
            @test all(pixel -> pixel[2] <= 3, seen[inner, inner])
            @test is_color(seen[35, 50], :white) && is_color(seen[66, 50], :white)
        end
    end

    @testset "Hexagons beside each other show no background between them" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        hexbin!(ax, [x for x in 0:0.01:1 for _ in 0:0.01:1], [y for _ in 0:0.01:1 for y in 0:0.01:1]; bins = 30, colormap = [:black, :black])
        limits!(ax, 0.1, 0.9, 0.1, 0.9)
        @test all(is_color(color, :black) for color in picture(fig)[100:250, 50:120])
    end

    @testset "Opaque lines and markers have the shape of transparent ones" begin
        draw(alpha) = begin
            fig, scene = pixels_scene()
            lines!(scene, [Point2f(10, 80), Point2f(35, 95), Point2f(40, 70)]; color = (:black, alpha), linewidth = 9)
            for (x, linecap) in ((50, :butt), (65, :square), (85, :round))
                linesegments!(scene, [Point2f(x, 75), Point2f(x + 5, 90)]; color = (:black, alpha), linewidth = 11, linecap)
            end
            lines!(scene, [Point2f(5, 60), Point2f(95, 65)]; color = (:black, alpha), linewidth = 3, linestyle = :dash)
            scatter!(scene, Point2f(25, 30); color = (:black, alpha), markersize = 40)
            scatter!(scene, [Point2f(60, 20), Point2f(60, 45)]; color = (:black, alpha), markersize = [5, 20])
            scatter!(scene, Point2f(85, 20); color = (:black, alpha), markersize = 20, marker = :star5, rotation = 0.3)
            scatter!(scene, Point2f(85, 45); color = (:black, alpha), markersize = 15, marker = :rect, rotation = 0.3)
            return picture(fig)
        end
        @test all(maximum(abs.(Int.(a) .- Int.(b))) < 130 for (a, b) in zip(draw(1), draw(0.99)))
    end

    @testset "A large plot looks like a small one, although its nearest piece is drawn first" begin
        t = range(0, 12; length = 2000)
        noise = [Point2f(x, sin(x) + 0.3sin(1000x)) for x in t]
        loop = [Point2f(sin(2x), cos(3x)) for x in t]
        for (plot!, points, options) in ((lines!, noise, (color = 1:2000, alpha = 0.3)), (lines!, noise, (color = :blue, linestyle = :dash, linewidth = 4)),
                (lines!, loop, (color = (:black, 0.4), linewidth = 10)), (lines!, noise, (color = 1:2000, linewidth = 3)), (linesegments!, noise, (color = 1:2000, linewidth = 3)),
                (scatter!, loop, (color = 1:2000, alpha = 0.3)),
                ## The empty corners of the stars may not count as layers, or the crowded places would get holes.
                (scatter!, noise, (color = (:blue, 0.5), marker = :star5, markersize = 20)))
            fig = Figure(size = (300, 200))
            ax = Axis(fig[1, 1])
            scatter!(ax, points[1:200:end]; markersize = 20, color = :orange)
            plot!(ax, points; options...)
            scatter!(ax, points[100:200:end]; markersize = 15, color = :green)
            small, large = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 1000; ftbc = true)
            far_off(a, b) = count(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) > 70, zip(a, b))
            seen = draw!(large, fig)
            @test far_off(draw!(small, fig), seen) <= 100
            limits!(ax, extrema(first, points) ./ 2, extrema(last, points) ./ 2)
            @test far_off(draw!(small, fig), draw!(large, fig)) <= 100
            @test draw!(large, fig) == draw!(OpenViewer(fig, 1000; ftbc = true), fig) != seen
        end
    end

    @testset "Large plots look the same however many of them share a texture" begin
        t = range(0, 12; length = 2000)
        curve(k) = [Point2f(x, sin(x + k) + 0.3sin(1000x)) for x in t]
        far_off(a, b) = count(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) > 70, zip(a, b))
        ## Small plots and one with other opacities lie between the large ones, and a second axis lies on the first.
        fig = Figure(size = (400, 200))
        ax, other = Axis(fig[1, 1]), Axis(fig[1, 2])
        lower = lines!(ax, curve(0); color = (:blue, 0.5), linewidth = 3)
        upper = lines!(ax, curve(1); color = :orange, linewidth = 3)
        between = scatter!(ax, curve(1)[1:100:end]; markersize = 15, color = :green)
        lines!(ax, curve(1.5)[1:50:end]; linewidth = 6, color = :magenta)
        lines!(ax, curve(1.8); color = :gray, alpha = 0.6)
        text!(ax, 6, 0; text = "between", fontsize = 40)
        lines!(ax, curve(2); color = (:black, 0.01), linewidth = 8)
        lines!(ax, curve(3); color = (:red, 0.4), linewidth = 3)
        elsewhere = lines!(other, curve(0); color = :blue)
        inset = Axis(fig[1, 1], width = 60, height = 50, halign = 0.9, valign = 0.9)
        lines!(inset, curve(4); color = (:purple, 0.4))
        translate!(inset.blockscene, 0, 0, 200)
        small, large = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 1000; ftbc = true)
        looks_right() = (drawn = draw!(large, fig); @test far_off(draw!(small, fig), drawn) <= 200; @test drawn == draw!(OpenViewer(fig, 1000; ftbc = true), fig); drawn)
        looks_right()
        ## With one texture for all, a change of one axis leaves the others as they are.
        for plot in (between, ax.scene.plots[4:end]..., inset.scene.plots[1])
            plot.visible = false
        end
        inset.blockscene.visible = false
        before = copy(looks_right())
        limits!(other, 2, 4, -1, 1)
        @test looks_right() != before
        lower.visible = false
        looks_right()
        upper.visible = false
        looks_right()
        lower.visible = upper.visible = true
        elsewhere.visible = false
        looks_right()
        elsewhere.visible = true
        looks_right()
    end

    @testset "A dashed line has gaps, which move with the line" begin
        fig, scene = pixels_scene()
        points = Observable([Point2f(0, 50), Point2f(30, 50), Point2f(100, 50)])
        lines!(scene, points; color = :black, linewidth = 4, linestyle = Linestyle([0, 2.5, 5]))
        viewer = TestViewer(fig)
        row(seen) = [is_color(seen[x, 50], :black) for x in 1:100]
        before = row(draw!(viewer, fig).picture)
        @test 40 <= count(before) <= 60
        @test before[1:20] == before[21:40] == before[61:80]
        points[] = [Point2f(10, 50), Point2f(40, 50), Point2f(110, 50)]
        after = row(draw!(viewer, fig).picture)
        @test !any(after[1:9]) && after[12:100] == before[2:90]
        ## The dashes go on over many points, and start again after a missing one.
        points[] = [Point2f(x, 50) for x in range(0, 100; length = 5001)]
        @test row(draw!(viewer, fig).picture) == before
        points[] = vcat([Point2f(0, 50), Point2f(NaN)], [Point2f(x, 50) for x in range(10, 110; length = 5001)])
        @test row(draw!(viewer, fig).picture)[12:100] == before[2:90]
        ## A gap stays empty too where many segments of a large line lie on a pixel.
        points[] = vcat(Point2f[(0, 50)], [Point2f(35.5 + 0.0005 * (-1)^i, 50) for i in 1:2000])
        @test !any(row(draw!(OpenViewer(fig, 1000; ftbc = true), fig))[32:40])
    end

    @testset "A figure stays at the upper left of a picture with another size" begin
        fig = Figure(size = (300, 200))
        lines!(Axis(fig[1, 1]; title = "Title"), 1:10)
        usual = picture(fig)
        for (width, height) in ((400, 280), (250, 150))
            other = Desktop.Picture(DEVICE, width, height)
            viewer = TestViewer(fig)
            draw!(viewer, fig)
            Desktop.draw!(viewer.figure, other, 1)
            both = (1:min(width, 300), 1:min(height, 200))
            ## The card rounds colors in another place of the picture differently. Where its edge cuts a line, a few pixels of that segment can change too.
            @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 1, zip(Desktop.pixels(other)[both...], usual[both...])) <= 5
        end
    end

    @testset "Letters keep their holes, and glow and stroke surround them" begin
        fig, scene = pixels_scene()
        text!(scene, 50, 50; text = "O", fontsize = 80, align = (:center, :center), color = :black)
        seen = picture(fig)
        @test is_color(seen[50, 50], :white)
        @test 500 < count_color(seen, :black) < 2500
        fig, scene = pixels_scene()
        text!(scene, 50, 50; text = "O", fontsize = 80, align = (:center, :center), color = :black, strokewidth = 3, strokecolor = :red)
        @test 300 < count_color(picture(fig), :red) < 2500
    end

    @testset "A line break shows nothing" begin
        (one_line, scene), (two_lines, other) = pixels_scene(), pixels_scene()
        text!(scene, [10, 10], [50, 20]; text = ["ab", "cd"], fontsize = 20)
        text!(other, 10, 20; text = "ab\ncd", fontsize = 20)
        count_ink(fig) = count(pixel -> !is_color(pixel, :white), picture(fig))
        @test count_ink(two_lines) ≈ count_ink(one_line) rtol = 0.05
    end

    @testset "A letter stays upright when another program, such as CairoMakie, has turned its font" begin
        FreeType = Makie.FreeTypeAbstraction.FreeType
        font = Makie.to_font(Makie.theme(:fonts).regular[])
        upright = WgpuMakie._glyph_outline(font, UInt64(20))
        turn!(matrix) = @lock font.lock FreeType.FT_Set_Transform(font, matrix, C_NULL)
        quarter = Ref(FreeType.FT_Matrix(0, -65536, 65536, 0))
        GC.@preserve quarter turn!(Base.unsafe_convert(Ptr{FreeType.FT_Matrix}, quarter))
        @test WgpuMakie._glyph_outline(font, UInt64(20)) == upright
        turn!(C_NULL)
    end

    @testset "A shape with an outline has its area at every size, and its stroke is complete" begin
        ## An L, which leaves the upper right of its rectangle empty and is not in the middle of the marker.
        corners = Point2f[(0, 0), (0.6, 0), (0.6, 0.2), (0.2, 0.2), (0.2, 0.8), (0, 0.8)]
        for size in (4, 12, 30, 80), strokewidth in (0, 3)
            fig, scene = pixels_scene()
            scatter!(scene, [15], [15]; marker = Makie.Polygon(corners), markersize = size, color = :black, strokewidth, strokecolor = :black)
            ## The stroke is round at the five outer corners, and overlaps itself at the inner one.
            stroke = 2.8 * size * strokewidth + (5pi / 4 - 1) * strokewidth^2
            ## A pixel is covered in steps of a quarter, so a side can lie a bit off.
            @test sum(pixel -> 1 - pixel[1] / 255, picture(fig; aaa = false)) ≈ 0.24 * size^2 + stroke atol = 1.5
        end
    end

    @testset "The stroke of an ellipse is as wide at its ends as at its sides" begin
        for marker in (:circle, Circle)
            fig, scene = pixels_scene()
            scatter!(scene, [50], [50]; marker, markersize = Vec2f(80, 20), color = :white, strokewidth = 6, strokecolor = :black)
            seen = picture(fig)
            @test count(x -> is_color(seen[x, 50], :black), 1:50) ≈ count(y -> is_color(seen[50, y], :black), 1:50) atol = 1
        end
    end

    @testset "A clip plane and the edge of a scene cut a plot" begin
        fig = Figure(size = (100, 100))
        scene = Scene(fig.scene; viewport = Rect2i(50, 0, 50, 100), camera = campixel!)
        lines!(scene, [-50, 50], [50, 50]; color = :black, linewidth = 10, clip_planes = [Plane3f(Point3f(25, 0, 0), Vec3f(-1, 0, 0))])
        seen = picture(fig)
        @test [is_color(seen[x, 50], :black) for x in (25, 45, 55, 70, 80)] == [false, false, true, true, false]
    end

    @testset "A plot of a scene outside of the picture shows when the scene comes into view" begin
        fig = Figure(size = (100, 100))
        area, color = Observable(Rect2i(0, 200, 100, 100)), Observable(:red)
        scene = Scene(fig.scene; viewport = area, camera = campixel!)
        scatter!(scene, [50], [50]; markersize = 40, marker = Rect, color)
        viewer = TestViewer(fig)
        @test is_color(draw!(viewer, fig).picture[50, 50], :white)
        color[] = :blue
        @test is_color(draw!(viewer, fig).picture[50, 50], :white)
        area[] = Rect2i(0, 0, 100, 100)
        @test is_color(draw!(viewer, fig).picture[50, 50], :blue)
    end

    @testset "A see-through plot shows what is under it, and the highest plot is on top" begin
        fig, scene = pixels_scene()
        square(color) = poly!(scene, Rect2f(20, 20, 60, 60); color)
        lifted = square(:red)
        translate!(lifted, 0, 0, 1)
        square(:blue)
        translate!(square((:lime, 0.5)), 0, 0, 2)
        @test is_color(picture(fig)[50, 50], Makie.RGBf(0.5, 0.5, 0))
    end
end

@testset "Plots with depth" begin
    # The user looks from above onto a scene of 100 x 100, where a higher `z` is nearer.
    box(x, y, z, side) = Rect3f(Point3f(x, y, z), Vec3f(side))

    @testset "What is nearer hides what is behind it, in any order of the plots" begin
        fig, scene = pixels_scene()
        mesh!(scene, box(40, 20, 50, 40); color = :red, shading = false)
        mesh!(scene, box(20, 20, 0, 40); color = :blue, shading = false)
        seen = picture(fig)
        @test is_color(seen[50, 60], :red) && is_color(seen[30, 60], :blue)
    end

    @testset "A line that passes the camera reaches the edge of the frame" begin
        for draw! in (lines!, linesegments!), linestyle in (:solid, :dot)
            fig = Figure(size = (100, 100))
            scene = Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = cam3d!)
            draw!(scene, [Point3f(0, 0, -1), Point3f(0, 1.6, 7)]; color = :red, linewidth = 5, linestyle)
            update_cam!(scene, Vec3f(-0.2, 0.5, 0), Vec3f(-0.2, 0.2, -1), Vec3f(0, 1, 0))
            seen = picture(fig)
            @test count_color(seen[:, 81:100], :red) > 20 && count_color(seen[:, 1:40], :red) == 0
        end
    end

    @testset "Light falls on a mesh from one side" begin
        for (light, place) in ((DirectionalLight(RGBf(1, 1, 1), Vec3f(1, 0, -1)), 25), (PointLight(RGBf(1, 1, 1), Point3f(100, 50, 60)), 75),
                (SpotLight(RGBf(1, 1, 1), Point3f(75, 50, 100), Vec3f(0, 0, -1), Vec2f(0.2, 0.3)), 75),
                (RectLight(RGBf(1, 1, 1), Rect2f(65, 0, 20, 100)), 75))
            fig = Figure(size = (100, 100))
            scene = Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = campixel!, lights = [AmbientLight(RGBf(0.1, 0.1, 0.1)), light])
            mesh!(scene, Sphere(Point3f(50, 50, 0), 40.0f0); color = :white)
            seen = picture(fig)
            @test seen[place, 50][1] > seen[100 - place, 50][1] + 40
        end
    end

    @testset "One mesh shows at many places, each with its own size and color" begin
        fig, scene = pixels_scene()
        places = Observable([Point3f(20, 50, 0), Point3f(50, 50, 0), Point3f(80, NaN, 0)])
        meshscatter!(scene, places; marker = box(-0.5, -0.5, -0.5, 1), markersize = [Vec3f(10), Vec3f(20, 40, 10), Vec3f(10)], color = [:red, :blue, :lime], shading = false)
        viewer = TestViewer(fig)
        seen = draw!(viewer, fig).picture
        @test [count_color(seen, c) for c in (:red, :blue, :lime)] == [100, 800, 0]
        places[] = [Point3f(20, 50, 0), Point3f(50, 50, 0), Point3f(80, 50, 0)]
        @test count_color(draw!(viewer, fig).picture, :lime) == 100
    end

    @testset "A volume shows its highest value, a surface, or smoke" begin
        values = zeros(Float32, 20, 20, 20)
        values[8:13, 8:13, 8:13] .= 1
        function seen(; kw...)
            fig, scene = pixels_scene()
            volume!(scene, 0 .. 100, 0 .. 100, 0 .. 100, values; colormap = [:red, :blue], colorrange = (0, 1), kw...)
            return picture(fig)
        end
        highest = seen(algorithm = :mip)
        @test is_color(highest[50, 50], :blue) && is_color(highest[10, 10], :red)
        surface = seen(algorithm = :iso, isovalue = 1, isorange = 0.4, shading = false)
        @test is_color(surface[50, 50], :blue) && is_color(surface[10, 10], :white)
        ## With an opacity of 1 for the length of the box, a share of 1 - 1/e of the light is held back.
        smoke = seen(algorithm = :absorption, absorption = 1, colormap = [:black, :black])
        @test smoke[50, 50][1] ≈ 255 / exp(1) atol = 3
    end

    @testset "A volume looks the same whether the graphics card or the shader mixes its values" begin
        fig, scene = pixels_scene()
        values = Observable([Float32(sin(i) * cos(j) + k / 4) for i in 1:6, j in 1:5, k in 1:4])
        volume!(scene, 0 .. 100, 0 .. 100, 0 .. 100, values; algorithm = :mip, colorrange = (0, 2))
        ## The library lets the graphics card mix them if it can, and a core in this session doesn't. FXAA is off, because a rounded value can decide whether it finds an edge.
        by_card, by_shader = TestViewer(fig; fxaa = false), OpenViewer(fig, 0; fxaa = false)
        ## Each of these changes the values, and the last one also the sides.
        for change in (identity, reverse, v -> permutedims(v, (3, 1, 2)))
            values[] = change(values[])
            one, other = copy(draw!(by_card, fig).picture), draw!(by_shader, fig)
            @test length(unique(one)) > 100
            @test all(((a, b),) -> all(abs.(Int.(Tuple(a)) .- Int.(Tuple(b))) .<= 3), zip(one, other))
        end
    end

    @testset "Voxels show their colors, with gaps between them" begin
        fig, scene = pixels_scene()
        voxels!(scene, 0 .. 100, 0 .. 100, 0 .. 100, reshape(UInt8[1, 2, 2, 0], 2, 2, 1); color = [:red, :blue], gap = 0.2, shading = false)
        seen = picture(fig)
        @test is_color(seen[25, 75], :red) && is_color(seen[75, 75], :blue) && is_color(seen[25, 25], :blue)
        @test is_color(seen[75, 25], :white) && is_color(seen[50, 75], :white)
        @test count_color(seen, :red) ≈ 40^2 atol = 100
        ## No voxels are nothing to draw.
        fig, scene = pixels_scene()
        voxels!(scene, 0 .. 100, 0 .. 100, 0 .. 100, zeros(UInt8, 0, 0, 0); color = [:red])
        @test !occursin("voxels", String(copy(WgpuMakie.describe(fig))))
    end

    @testset "Each side of a voxel shows its part of a picture" begin
        ## Four colors, the first index to the right and the second one up.
        colors = Makie.to_color.([:red :blue; :lime :yellow])
        part(i, j) = (Point2f((i - 1) / 2, (j - 1) / 2), Vec2f(0.5))
        function seen(parts; options...)
            fig, scene = pixels_scene()
            voxels!(scene, 0 .. 100, 0 .. 100, 0 .. 100, reshape(UInt8[1, 2, 2, 0], 2, 2, 1); color = colors, uv_transform = parts, shading = false, options...)
            return picture(fig)
        end
        ## Number 1 shows the whole picture, and number 2 its lower right quarter.
        whole = seen([(Point2f(0), Vec2f(1)), part(2, 1)])
        @test [whole[x, y] for x in (12, 37), y in (88, 62)] .|> (pixel -> Tuple(pixel[1:3])) == Tuple.(rgb.(colors))
        @test is_color(whole[75, 75], :lime) && is_color(whole[25, 25], :lime) && is_color(whole[75, 25], :white)
        ## The camera looks at the side +z, which is the last one.
        parts = [part(1, 1) for number in 1:2, side in 1:6]
        parts[1, 6], parts[2, 6] = part(1, 2), part(2, 2)
        sides = seen(parts; gap = 0.2)
        @test is_color(sides[25, 75], :blue) && is_color(sides[75, 75], :yellow) && is_color(sides[50, 75], :white)
        @test count_color(sides, :red) == 0
    end

    @testset "See-through plots look the same in any order" begin
        function seen(order)
            fig, scene = pixels_scene()
            mesh!(scene, box(0, 0, 0, 30); color = :gray, shading = false)
            for (z, color) in order
                mesh!(scene, Rect3f(Point3f(0, 0, z), Vec3f(60, 60, 0)); color = (color, 0.5), transparency = true, shading = false)
            end
            return picture(fig)
        end
        order = [(50, :red), (60, :blue), (-50, :lime)]
        one, other = seen(order), seen(reverse(order))
        @test maximum(maximum(abs.(Int.(a) .- Int.(b))) for (a, b) in zip(one, other)) <= 1
        ## The green one lies behind the gray box.
        @test one[10, 90][2] < one[50, 50][2]
        @test is_color(one[90, 50], :white)
    end

    @testset "In space, near pieces cover far ones: $name" for (name, draw!) in (
            "markers" => (scene, points, colors) -> scatter!(scene, points; color = colors, markersize = 40),
            "segments" => (scene, points, colors) -> linesegments!(scene, [point + Point3f(0, 0.4side, 0) for point in points for side in (-1, 1)]; color = repeat(colors; inner = 2), linewidth = 30),
            "triangles" => (scene, points, colors) -> mesh!(scene, [point + 0.5f0 * corner for point in points for corner in (Point3f(-1, -1, 0), Point3f(1, -1, 0), Point3f(0, 1, 0))],
                collect(reshape(1:(3 * length(points)), 3, :)'); color = repeat(colors; inner = 3), shading = NoShading),
            "meshes" => (scene, points, colors) -> meshscatter!(scene, points; color = colors, markersize = 0.3, shading = NoShading),
            "a plot for each" => (scene, points, colors) -> foreach((point, color) -> scatter!(scene, point; color, markersize = 40), points, colors),
            "markers and meshes" => (scene, points, colors) -> foreach(points, colors) do point, color
                point[3] > 0.5 || -0.5 < point[3] < 0.1 ? scatter!(scene, point; color, markersize = 40) : meshscatter!(scene, [point]; color = [color], markersize = 0.3, shading = NoShading)
            end,
        )
        points = [Point3f(0.02i, 0.03i, 0.4i) for i in -3:3]
        colors = [RGBAf(color.r, color.g, color.b, 0.6) for color in Makie.wong_colors()]
        function seen(order, eye)
            fig = Figure(size = (100, 100))
            ax = LScene(fig[1, 1]; show_axis = false)
            draw!(ax, points[order], colors[order])
            update_cam!(ax.scene, Vec3f(0, 0, eye), Vec3f(0), Vec3f(0, 1, 0))
            return picture(fig)
        end
        for (eye, nearest) in ((5, last(colors)), (-5, first(colors)))
            frame = seen(1:7, eye)
            @test all(order -> maximum(maximum(abs.(Int.(a) .- Int.(b))) for (a, b) in zip(frame, seen(order, eye))) <= 1, (7:-1:1, [4, 1, 6, 2, 7, 3, 5]))
            ## At least 0.6 of the color in the middle is that of the nearest piece, and the rest has some of all others.
            middle = frame[50, 50][1:3] ./ 255
            @test all(middle .>= 0.6 .* (nearest.r, nearest.g, nearest.b) .- 0.01) && all(middle .<= 0.6 .* (nearest.r, nearest.g, nearest.b) .+ 0.41)
        end
    end

    @testset "A dense plot looks the same from the nearest piece on: $name" for (name, add!) in (
            "circles" => (scene, points, color) -> scatter!(scene, points; color, markersize = 12),
            "spheres" => (scene, points, color) -> meshscatter!(scene, points; color, markersize = 0.05),
            "circles and spheres" => (scene, points, color) -> (scatter!(scene, points[1:2:end]; color = color[1:2:end], markersize = 12); meshscatter!(scene, points[2:2:end]; color = color[2:2:end], markersize = 0.05)),
        )
        random = Makie.Random.Xoshiro(1)
        points = 0.5f0 .* randn(random, Point3f, 40_000)
        fig = Figure(size = (200, 200))
        ax = LScene(fig[1, 1]; show_axis = false)
        add!(ax, points, [RGBAf(p[1] + 0.5, p[2] + 0.5, p[3] + 0.5, 0.4) for p in points])
        mesh!(ax, Rect3f(Point3f(-0.3), Vec3f(1)); color = :gray)
        farthest_first, nearest_first = [copy(draw!(OpenViewer(fig, fewest), fig)) for fewest in (typemax(Int), 1000)]
        ## The edges of spheres and of the box are a little different, because the texture has one color for a pixel.
        differ = Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 20, zip(farthest_first, nearest_first))
        @test differ <= (name == "circles" ? 0 : 0.02) * length(nearest_first)
    end

    @testset "A dense curve of circles has no holes, $name" for (name, add_axis, point) in (
            ("in a plane", Axis, (t, noise) -> Point2f(t, sin(6t) + noise)),
            ("in space", place -> LScene(place; show_axis = false), (t, noise) -> Point3f(t, sin(6t) + noise, t)),
        )
        random = Makie.Random.Xoshiro(1)
        fig = Figure(size = (200, 200))
        scatter!(add_axis(fig[1, 1]), [point(t, 0.2f0 * randn(random, Float32)) for t in range(0.0f0, 2.0f0, 60_000)]; color = (:blue, 0.3), markersize = 9)
        all_pieces, few_pieces = [copy(draw!(OpenViewer(fig, fewest; ftbc = fewest == 1000), fig)) for fewest in (typemax(Int), 1000)]
        @test maximum(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))), zip(all_pieces, few_pieces)) <= 40
    end

    @testset "With `transparency = true`, crossing planes mix, in whichever order they come: $name" for (name, count) in ("beside sorted plots" => 100, "beside plots drawn from the nearest piece on" => 2000)
        random = Makie.Random.Xoshiro(1)
        spots, colors = [Point3f(0, isodd(i) ? 2.5 : -2.5, 0) .+ 0.2f0 .* randn(random, Point3f) for i in 1:count], RGBAf.(rand(random, Makie.RGBf, count), 0.5)
        function planes(order, opacity = 0.5)
            fig = Figure(size = (200, 200))
            ax = LScene(fig[1, 1]; show_axis = false)
            scatter!(ax, spots; color = colors, markersize = 8)
            for (x, color) in [(-1, (:red, opacity)), (1, (:blue, opacity))][order]
                mesh!(ax, Point3f[(-1, -1, -x), (1, -1, x), (1, 1, x), (-1, 1, -x)], [1 2 3; 1 3 4]; color, transparency = true, shading = NoShading)
            end
            update_cam!(ax.scene, Vec3f(0, 0, 5), Vec3f(0), Vec3f(0, 1, 0))
            return copy(draw!(OpenViewer(fig, 1000), fig))
        end
        frame = planes(1:2)
        @test maximum(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))), zip(frame, planes(2:-1:1))) <= 1
        ## The plane that is nearer on its side counts more there.
        left, right = frame[85, 100], frame[115, 100]
        @test left[3] > right[3] && left[1] < right[1] || left[3] < right[3] && left[1] > right[1]
        ## Whatever is beside the planes looks the same as without them.
        @test frame[:, 1:40] == planes(1:2, 0)[:, 1:40]
    end

    @testset "Plots that something shows through can hide, become opaque and come back" begin
        fig = Figure(size = (100, 100))
        ax = LScene(fig[1, 1]; show_axis = false)
        plots = [scatter!(ax, [Point3f(0, 0, i), Point3f(0.1, 0, -i)]; color = [(:red, 0.5), (:blue, 0.5)], markersize = 40) for i in 1:2]
        viewer = TestViewer(fig)
        first = draw!(viewer, fig).picture
        plots[1].visible = plots[2].visible = false
        @test draw!(viewer, fig).picture != first
        plots[2].visible = true
        plots[2].color = [:red, :blue]
        @test draw!(viewer, fig).picture == picture(fig)
        plots[1].visible = true
        plots[2].color = [(:red, 0.5), (:blue, 0.5)]
        @test draw!(viewer, fig).picture == first
    end

    @testset "A large plot can hide and come back: $name" for (name, plot!) in ("a line" => lines!, "markers" => scatter!)
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        plot = plot!(ax, [Point2f(sin(2t), cos(3t)) for t in range(0, 12; length = 2000)]; color = :blue)
        viewer = OpenViewer(fig, 1000; ftbc = true)
        first = draw!(viewer, fig)
        plot.visible = false
        @test draw!(viewer, fig) != first
        limits!(ax, -0.5, 0.5, -0.5, 0.5)
        draw!(viewer, fig)
        plot.visible = true
        @test draw!(viewer, fig) == draw!(OpenViewer(fig, 1000; ftbc = true), fig) != first
    end
end

@testset "The viewer gets only what changed, and draws the same as a new one" begin
    fig = Figure(size = (400, 300))
    ax = Axis(fig[1, 1]; title = "Signal")
    x = collect(range(0, 10; length = 20_000))
    y, color, note = Observable(sin.(x)), Observable(:red), Observable("note")
    lines!(ax, x, y; color)
    points = scatter!(ax, x[1:100:end], cos.(x[1:100:end]); color = x[1:100:end])
    text!(ax, 3, 0; text = note)
    viewer = TestViewer(fig)
    all_bytes = draw!(viewer, fig).bytes
    @test all_bytes > 8 * 20_000
    is_same(seen) = seen.picture == picture(fig)
    changes = (
        ("nothing", () -> nothing, 30_000),
        ("a color", () -> color[] = :blue, 30_000),
        ("the limits", () -> limits!(ax, 2, 4, -1, 1), 60_000),
        ("a text that vanishes", () -> note[] = "", 30_000),
        ("the points", () -> y[] = 0.5 .* y[], all_bytes),
        ("a plot less", () -> delete!(ax, points), 60_000),
        ("a plot more", () -> heatmap!(ax, 2:0.5:4, -1:0.5:1, rand(5, 5)), 60_000),
        ("an axis more", () -> scatter!(Axis(fig[1, 2]), 1:3), 200_000),
    )
    for (what, change!, most) in changes
        @testset "$what" begin
            change!()
            Makie.update_state_before_display!(fig)
            seen = draw!(viewer, fig)
            @test seen.bytes < most
            @test is_same(seen)
        end
    end
end

@testset "A zoom of a heatmap sends no cells" begin
    count, few = 300, 60_000
    ends = range(0, 1; length = count + 1)
    for (cells, edges, numbers) in (("even", ends, 1), ("even, as a vector", collect(Float32, ends), 1), ("uneven", ends .^ 2, 5))
        @testset "$cells" begin
            fig = Figure(size = (400, 300))
            ax = Axis(fig[1, 1])
            plot = heatmap!(ax, edges, edges, rand(Float32, count, count))
            viewer = TestViewer(fig)
            ## Even cells are one rectangle, so only their values are sent.
            sent = draw!(viewer, fig).bytes
            @test numbers * 4 * count^2 < sent && (numbers > 1 || sent < 4 * count^2 + few)
            limits!(ax, 0.2, 0.6, 0.1, 0.9)
            zoomed = draw!(viewer, fig)
            @test zoomed.bytes < few
            @test zoomed.picture == picture(fig)
            plot[3] = rand(Float32, count, count)
            @test draw!(viewer, fig).bytes < 4 * count^2 + few
        end
    end
end

# The picture of a moment between two figures, for a function that gives it for each moment.
function transition(first, second; px = 1)
    picture = Desktop.Picture(DEVICE, (px .* size(first.scene))...)
    figure = Desktop.Figure(DEVICE, picture)
    for (state, fig) in enumerate((first, second))
        description = Description(; transitions = true)
        bytes = copy(describe!(description, fig))
        Desktop.tell!(figure, bytes, description.new_arrays; state)
    end
    return function (moment)
        Desktop.draw_between!(figure, picture, 1, 2, moment, px)
        return Desktop.pixels(picture)
    end
end
# The middle of all pixels that are not white, and how many there are.
function middle_of_ink(picture)
    ink = findall(pixel -> !is_color(pixel, :white), picture)
    return isempty(ink) ? (NaN, NaN, 0) : (sum(i -> i[1], ink) / length(ink), sum(i -> i[2], ink) / length(ink), length(ink))
end

@testset "A figure turns into another one" begin
    @testset "It starts as the first figure and ends as the second" begin
        first, second = Figure(size = (300, 200)), Figure(size = (300, 200))
        lines!(Axis(first[1, 1]; title = "Before"), 1:10)
        scatter!(Axis(second[1, 1]; title = "After", ylabel = "volts"), 1:5, 1:5)
        at = transition(first, second)
        at(0.5)
        @test at(0) == picture(first)
        @test at(1) == picture(second)
    end

    @testset "A marker moves, grows and changes its color" begin
        (first, one), (second, other) = pixels_scene(), pixels_scene()
        scatter!(one, [20], [50]; color = :red, markersize = 10, marker = :rect)
        scatter!(other, [80], [50]; color = :blue, markersize = 20, marker = :rect)
        at = transition(first, second)
        x, y, ink = middle_of_ink(at(0.5))
        @test abs(x - 50.5) < 1 && abs(y - 50.5) < 1
        @test middle_of_ink(at(0))[3] < ink < middle_of_ink(at(1))[3]
        @test is_color(at(0.5)[50, 50], Makie.RGBf(0.5, 0, 0.5))
    end

    @testset "Each marker changes its own color" begin
        (first, one), (second, other) = pixels_scene(), pixels_scene()
        scatter!(one, [20, 80], [50, 50]; color = [:red, :lime], markersize = 20, marker = :rect)
        scatter!(other, [20, 80], [50, 50]; color = [:blue, :black], markersize = 20, marker = :rect)
        seen = transition(first, second)(0.5)
        @test is_color(seen[20, 50], Makie.RGBf(0.5, 0, 0.5)) && is_color(seen[80, 50], Makie.RGBf(0, 0.5, 0))
    end

    @testset "A line gets more points on the way" begin
        (first, one), (second, other) = pixels_scene(), pixels_scene()
        lines!(one, [0, 100], [20, 20]; linewidth = 4, color = :black)
        lines!(other, 0:10:100, fill(80, 11); linewidth = 4, color = :black)
        seen = transition(first, second)(0.5)
        @test all(is_color(seen[x, 50], :black) for x in 5:10:95)
        @test count_color(seen, :black) ≈ 400 atol = 20
    end

    @testset "What only one figure has fades" begin
        (first, one), (second, other) = pixels_scene(), pixels_scene()
        poly!(other, Rect2f(20, 20, 60, 60); color = :black)
        @test is_color(transition(first, second)(0.25)[50, 50], Makie.RGBf(0.75, 0.75, 0.75))
        @test is_color(transition(second, first)(0.25)[50, 50], Makie.RGBf(0.25, 0.25, 0.25))
    end

    @testset "A plot waits until another one in its place is gone, and only then" begin
        ## Two scenes beside each other. In the left one, a blue square takes the place of a red one. In the right one, a green square is added.
        function squares(is_first)
            fig = Figure(size = (200, 100))
            left, right = (Scene(fig.scene; viewport = Rect2i(x, 0, 100, 100), camera = campixel!) for x in (0, 100))
            is_first ? poly!(left, Rect2f(20, 20, 60, 60); color = :red) : scatter!(left, [50], [50]; marker = :rect, markersize = 90, color = :blue)
            is_first || poly!(right, Rect2f(20, 20, 60, 60); color = :lime)
            return fig
        end
        at = transition(squares(true), squares(false))
        early, late = copy(at(0.3)), copy(at(0.7))
        redness((red, green, blue)) = Int(red) - Int(blue)
        @test redness(early[50, 50]) > 100 && early[50, 50][2] == early[50, 50][3]
        @test redness(late[50, 50]) < -100 && late[50, 50][1] == late[50, 50][2]
        @test is_color(early[150, 50], Makie.RGBf(0.7, 1, 0.7))
    end

    @testset "A shader says how a part appears" begin
        (empty, _), (full, scene) = pixels_scene(), pixels_scene()
        lines!(scene, [0, 100], [80, 80]; linewidth = 10, color = :black)
        linesegments!(scene, [0, 100], [60, 60]; linewidth = [10, 10], color = :black)
        scatter!(scene, [30], [30]; markersize = 40, marker = :rect, color = :red)
        text!(scene, 80, 30; text = "o", fontsize = 60, align = (:center, :center), color = :blue)
        WgpuMakie.set_transitions!(full, WgpuMakie.Shader(WgpuMakie.Shaders.Shrink))
        for (at, share) in ((transition(empty, full), 0.5), (transition(full, empty), 0.5), (transition(empty, full), 1))
            seen = at(share)
            @test count_color(seen[50, 1:50], :black) ≈ 20share atol = 2
            @test count_color(seen[1:60, 70], :red) ≈ 24share atol = 2
        end
        letter(share) = count_color(transition(empty, full)(share), :blue)
        @test 0.1 < letter(0.5) / letter(1) < 0.35
    end

    @testset "A text that melts by default is written if a shader says so" begin
        (first, one), (second, other) = pixels_scene(), pixels_scene()
        text!(one, 50, 50; text = "on", fontsize = 40, align = (:center, :center), color = :black)
        plot = text!(other, 50, 50; text = "off", fontsize = 40, align = (:center, :center), color = :black)
        amount(at) = count_color(at(0.5), :black)
        melted = amount(transition(first, second))
        WgpuMakie.set_transitions!(second, WgpuMakie.Shader(plot => WgpuMakie.Shaders.Write))
        @test amount(transition(first, second)) < 0.8 * melted
    end

    @testset "Only a text that can melt is described for it" begin
        ## Finding how heavy the drops of a string must be takes time, and a figure can have many labels.
        fig = Figure()
        ax = Axis(fig[1, 1]; title = "a title")
        text!(ax, rand(Point2f, 500); text = string.(1:500))
        description = Description(transitions = true)
        describe!(description, fig)
        texts = Makie.collect_atomic_plots(Makie.get_scene(fig))
        with_strings = [k for k in keys(description.arrays) if k[2] == "strings"]
        @test count(plot -> plot isa Makie.Text, texts) > 3
        @test length(with_strings) == 1
    end

    @testset "A tick keeps its value and moves with the axis" begin
        figures = map(((0, 10), (0, 5))) do limits
            fig = Figure(size = (300, 200), figure_padding = 30)
            ax = Axis(fig[1, 1]; limits = (limits, (0, 1)), xticks = [0, 5], xgridcolor = :red, xgridwidth = 5)
            hideydecorations!(ax)
            hidexdecorations!(ax; grid = false)
            hidespines!(ax)
            fig
        end
        at = transition(figures...)
        ## The grid line of 5 goes from the middle of the axis to its right end.
        right_line(moment) = maximum(i -> i[1], findall(pixel -> is_color(pixel, :red), at(moment)))
        start, half, stop = right_line.((0, 0.5, 1))
        @test start < stop - 100
        @test half ≈ (start + stop) / 2 atol = 2
    end

    @testset "What disappears from an axis that turns around stays where it was" begin
        figures = map((true, false)) do is_first
            fig = Figure(size = (300, 200), figure_padding = 30)
            ax = Axis(fig[1, 1]; limits = is_first ? (-180, 180, 0, 1) : (0, 2, 0, 1), xreversed = is_first, xticks = is_first ? [90] : [1.5], xgridcolor = :red, xgridwidth = 5)
            hideydecorations!(ax)
            hidexdecorations!(ax; grid = false)
            hidespines!(ax)
            is_first && scatter!(ax, 90, 0.5; marker = :rect, markersize = 20, color = :blue)
            fig
        end
        at = transition(figures...)
        ## Halfway to white, both colors have most of their red or blue left.
        is_like((red, _, blue), color) = color === :blue ? blue > 230 && red < 180 : red > 230 && blue < 180
        center(moment, color) = (places = findall(pixel -> is_like(pixel, color), at(moment)); sum(i -> i[1], places) / length(places))
        @test center(0.4, :blue) ≈ center(0, :blue) atol = 1
        @test center(0.1, :red) ≈ center(0, :red) atol = 1
    end

    @testset "An entry of a legend stays the same entry when another one comes before it" begin
        "The names of the markers of a legend with these labels, and those of its texts."
        function parts(labels)
            fig = Figure()
            plots = [scatter!(Axis(fig[1, 1]), 1:2) for _ in labels]
            legend = Legend(fig[1, 2], plots, labels, "Group")
            names = WgpuMakie.part_names(fig)
            texts = [names[objectid(scene)] for scene in legend.scene.children if first(scene.plots) isa Makie.Text]
            return [names[objectid(plot)] for plot in legend.scene.plots[2:end]], texts
        end
        @test parts(["odd"]) == (["legend 1/entry odd/marker"], ["legend 1/title 1", "legend 1/entry odd/label"])
        @test parts(["even", "odd"]) == (["legend 1/entry even/marker", "legend 1/entry odd/marker"],
            ["legend 1/title 1", "legend 1/entry even/label", "legend 1/entry odd/label"])
        @test parts([nothing, "odd"])[1] == ["legend 1/entry odd/marker"]
        @test parts([rich("a", subscript("1")), "a1"])[1] == ["legend 1/entry a1/marker", "legend 1/entry a1 (2)/marker"]
    end
    @testset "A text melts into another one, and a new one is written" begin
        (first, one), (second, other), (empty, _) = pixels_scene(), pixels_scene(), pixels_scene()
        text!(one, 50, 50; text = "on", fontsize = 40, align = (:center, :center), color = :black)
        text!(other, 50, 50; text = "off", fontsize = 40, align = (:center, :center), color = :black)
        amount(seen) = count_color(seen, :black)
        melts, written = transition(first, second), transition(empty, second)
        ## The drops keep the ink of the letters, so that the text looks as heavy all the way.
        ink(seen) = sum(pixel -> 1 - Float64(pixel[2]) / 255, seen)
        rest = ink(melts(0)), ink(melts(1))
        @test all(0.8 * minimum(rest) .< ink.(melts.(0.1:0.1:0.9)) .< 1.2 * maximum(rest))
        @test melts(0.5) != melts(0)
        @test middle_of_ink(written(0.2))[3] > 0
        @test amount(written(0.4)) < amount(written(0.8)) < amount(written(1))
    end
end

# A figure whose core plays its changes. The test says what time it is.
struct Player{F}
    fig::F
    description::Description
    core::ViewerCore.Viewer
    figure::Desktop.Figure
    picture::Desktop.Picture
end
function Player(fig)
    picture = Desktop.Picture(DEVICE, size(fig.scene)...)
    player = Player(fig, Description(; transitions = true), ViewerCore.Viewer(), Desktop.Figure(DEVICE, picture), picture)
    tell!(player)
    return player
end
function tell!(player::Player)
    (; fig, description, core, figure, picture) = player
    empty!(description.names)
    Desktop.run!(figure, picture, ViewerCore.read!(core, copy(describe!(description, fig))).words, description.new_arrays)
    return
end
function play!(change!, player::Player; seconds = 1, ease = Float32[0, 1])
    change!()
    player.description.play = (seconds, ease)
    return tell!(player)
end
function see(player::Player, time)
    (; core, figure, picture) = player
    Desktop.run!(figure, picture, ViewerCore.draw_now!(core, Float64(time), picture.width, picture.height, 1.0f0).words)
    return Desktop.pixels(picture)
end
plays(player::Player) = ViewerCore.is_playing(player.core)
# How much two pictures differ, from 0 to 1.
difference(a, b) = sum(maximum(abs.(Int.(x) .- Int.(y))) for (x, y) in zip(a, b)) / 255 / length(a)

@testset "The core plays the change of a figure" begin
    axis_figure() = (fig = Figure(size = (300, 200)); (fig, Axis(fig[1, 1]; title = "Before", limits = (0, 10, 0, 10))))

    @testset "It starts as the figure was, and ends as the figure is, after the time that it takes" begin
        fig, ax = axis_figure()
        line, dots = lines!(ax, 0:10, 0:10), scatter!(ax, 0:10, 10:-1:0; color = :red)
        player = Player(fig)
        before = see(player, 5)
        play!(player; seconds = 2) do
            limits!(ax, 0, 5, 0, 20)
            ax.title = "After"
            line[2] = fill(3, 11)
            delete!(ax, dots)
        end
        @test difference(see(player, 100), before) < 1e-3
        see(player, 100)
        half = see(player, 101)
        @test plays(player) && difference(half, before) > 0.01
        @test difference(see(player, 101.5), half) > 0.001
        after = see(player, 102.1)
        @test !plays(player)
        @test after == picture(fig)
    end

    @testset "What lies over an axis and disappears fades: $name" for (name, add!) in (
            ("a legend", (fig, ax) -> axislegend(ax)),
            ("an inset", (fig, ax) -> Axis(fig[1, 1]; width = 80, height = 60, tellwidth = false, tellheight = false, backgroundcolor = :orange)),
        )
        fig, ax = axis_figure()
        lines!(ax, 0:10, 0:10; label = "Line")
        block = add!(fig, ax)
        player = Player(fig)
        before = see(player, 0)
        play!(() -> delete!(block), player)
        @test difference(see(player, 0), before) < 1e-3
        see(player, 0)
        half, after = see(player, 0.5), see(player, 1.1)
        @test difference(half, before) > 0.001 && difference(half, after) > 0.001
        @test after == picture(fig)
    end

    @testset "The moments are those between the two figures" begin
        fig, scene = pixels_scene()
        dot = scatter!(scene, [Point2f(20, 50)]; color = :black, markersize = 10, marker = :rect)
        place(player, time) = middle_of_ink(see(player, time))[1]
        player = Player(fig)
        see(player, 0)
        play!(() -> dot[1] = [Point2f(80, 50)], player)
        foreach(_ -> see(player, 0), 1:2)
        @test place(player, 0.5) ≈ 50.5 atol = 1
        @test place(player, 0.75) ≈ 65.5 atol = 1
        see(player, 2)
        ## Most of the way back happens in the first half.
        play!(() -> dot[1] = [Point2f(20, 50)], player; ease = Float32[0, 0.9, 1])
        foreach(_ -> see(player, 0), 1:2)
        @test place(player, 0.5) ≈ 26.5 atol = 1
    end

    @testset "A change while it plays moves its end" begin
        fig, scene = pixels_scene()
        dot = scatter!(scene, [Point2f(20, 50)]; color = :black, markersize = 10, marker = :rect)
        player = Player(fig)
        see(player, 0)
        play!(() -> dot[1] = [Point2f(80, 50)], player)
        foreach(_ -> see(player, 0), 1:2)
        see(player, 0.25)
        dot[1] = [Point2f(40, 50)]
        tell!(player)
        @test middle_of_ink(see(player, 0.5))[1] ≈ 30.5 atol = 1
        @test plays(player)
        @test see(player, 1) == picture(fig)
    end

    @testset "Another one starts from the moment that shows: $name" for (name, first!, second!) in (
            ("back to the start", (fig, ax, plots) -> limits!(ax, 0, 5, 0, 20), (fig, ax, plots) -> limits!(ax, 0, 10, 0, 10)),
            ("ticks that come and go", (fig, ax, plots) -> limits!(ax, 0, 5, 0, 20), (fig, ax, plots) -> limits!(ax, 0, 7, 5, 9)),
            ("new values", (fig, ax, plots) -> (plots[1][2] = 10:-1:0; plots[2].color = :lime), (fig, ax, plots) -> (plots[1][2] = fill(5, 11); plots[2].markersize = 30)),
            ("a plot that goes", (fig, ax, plots) -> delete!(ax, plots[2]), (fig, ax, plots) -> limits!(ax, 0, 20, 0, 20)),
            ("a plot that comes, and goes again", (fig, ax, plots) -> push!(plots, barplot!(ax, 1:3, 4:6)), (fig, ax, plots) -> delete!(ax, plots[3])),
            ("a legend that comes, and goes again", (fig, ax, plots) -> push!(plots, axislegend(ax, [plots[1]], ["Line"])), (fig, ax, plots) -> delete!(plots[3])),
            ("a text whose axis zooms, and other letters", (fig, ax, plots) -> (push!(plots, text!(ax, 3, 3; text = "Text")); limits!(ax, 0, 6, 0, 8)), (fig, ax, plots) -> (plots[3].text = "Letters")),
            ("an inset that comes, and another title", (fig, ax, plots) -> Axis(fig[1, 1]; width = 80, height = 60), (fig, ax, plots) -> (ax.title = "After")),
            ("another title", (fig, ax, plots) -> (ax.title = "Between"), (fig, ax, plots) -> (ax.title = "After")),
        )
        fig, ax = axis_figure()
        plots = Any[lines!(ax, 0:10, 0:10; linewidth = 3), scatter!(ax, 0:10, 10:-1:0; color = :red, markersize = 15)]
        player = Player(fig)
        see(player, 0)
        for share in (0.4, 0.7)
            play!(() -> first!(fig, ax, plots), player)
            foreach(_ -> see(player, 0), 1:2)
            shown = see(player, share)
            play!(() -> second!(fig, ax, plots), player)
            @test difference(see(player, 10), shown) < 0.002
            foreach(time -> see(player, time), 10:0.2:10.8)
            @test see(player, 11.1) == picture(fig)
            name == "a plot that goes" && break
        end
    end

    @testset "It gives its memory back" begin
        fig, ax = axis_figure()
        line = lines!(ax, 1:1000, rand(1000))
        player = Player(fig)
        see(player, 0)
        blocks(region) = (count = 0; for list in (region.block, region.spare); while list != 0; count += 1; list = ViewerCore.load(ViewerCore.Address, list); end; end; count)
        counts = map(1:20) do i
            play!(() -> line[2] = rand(1000), player)
            foreach(time -> see(player, time), (0, 0, 0.5))
            play!(() -> limits!(ax, 0, 100i, 0, 1), player)
            foreach(time -> see(player, time), (0, 0, 0.5, 2))
            core = player.core.core
            blocks(core.region) + blocks(core.between.region)
        end
        @test counts[5] == counts[20]
    end
end

@testset "Spheres look the same without triangles" begin
    ## A plot of 10,000 spheres is drawn without triangles. Most of these have no place, so that a plot with the other 1000 looks the same.
    count = 1000
    random = Makie.Random.Xoshiro(1)
    places, colors = randn(random, Point3f, count) ./ 3, rand(random, Makie.RGBf, count)
    turns = [Makie.qrotation(Vec3f(1, 2, 3), i) for i in 1:count]
    for alpha in (1, 0.5), projectiontype in (Makie.Perspective, Makie.Orthographic), (name, eye, markersize) in (
            ("spheres", Vec3f(2), fill(Vec3f(0.06), count)),
            ("turned ellipsoids", Vec3f(2), fill(Vec3f(0.03, 0.06, 0.12), count)),
            ("spheres around the user", Vec3f(0.8, 0, 0), fill(Vec3f(0.03), count)),
        )
        @testset "$name, $projectiontype, opacity $alpha" begin
            pictures = map((9000, 0)) do missing
                fig = Figure(size = (200, 200))
                scene = LScene(fig[1, 1]; show_axis = false).scene
                add(values, value) = [values; fill(value, missing)]
                meshscatter!(scene, add(places, Point3f(NaN)); color = RGBAf.(add(colors, colors[1]), alpha), markersize = add(markersize, markersize[1]), rotation = add(turns, turns[1]))
                lines!(scene, places[1:2]; color = (:black, 0.5))
                cam3d!(scene; projectiontype)
                Makie.update_cam!(scene, eye, Vec3f(0))
                copy(picture(fig; px = 2, gbaa = false))
            end
            differ = Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 40, zip(pictures...))
            @test 0 < differ < 0.01 * length(first(pictures))
        end
    end
end

@testset "A line has no holes where many points lie in one pixel" begin
    count = 200_000
    t = range(0, 1; length = count)
    walk = cumsum(randn(Makie.Random.Xoshiro(1), count))
    for (name, points) in ("a smooth curve" => Point2f.(t, sin.(20t)), "a random walk" => Point2f.(t, walk)), linewidth in (1.5, 6)
        ## A line in one color, drawn whole, shows which pixels it covers. It is not quite opaque, so that it has soft edges as the other one does.
        frames = map(((:black, 0.99), fill(RGBAf(0, 0, 0, 1), count))) do color
            fig = Figure(size = (300, 200))
            ax = Axis(fig[1, 1])
            hidedecorations!(ax)
            lines!(ax, points; color, linewidth = color isa Tuple ? linewidth : fill(Float32(linewidth), count))
            ## The segments of the first line have round ends, so the ends of the two lines differ. They lie outside.
            xlims!(ax, 0.05, 0.95)
            viewer = color isa Tuple ? OpenViewer(fig, typemax(Int)) : OpenViewer(fig, 1000; ftbc = true)
            copy(draw!(viewer, fig))
        end
        @testset "$name, $linewidth wide" begin
            @test !any(((covered, seen),) -> is_color(covered, :black) && seen[1] > 100, zip(frames...))
        end
    end
end

@testset "A large plot looks the same without the pieces that are hidden" begin
    count = 2000
    ## Always the same numbers, because two pieces with the same depth at one place may give a pixel another color.
    random = Makie.Random.Xoshiro(1)
    spots, colors = randn(random, Point2f, count), rand(random, Makie.RGBf, count)
    ball = [Point3f(p / hypot(p...)) for p in randn(random, Point3f, count)]
    ## The segments of a line hide each other only if they are short.
    spiral = [Point3f(sqrt(1 - z^2) * cos(100z), sqrt(1 - z^2) * sin(100z), z) for z in range(-1, 1; length = count)]
    axis(draw!) = (fig = Figure(size = (300, 200)); ax = Axis(fig[1, 1]); draw!(ax); (fig, () -> limits!(ax, -1, 0.5, -0.5, 1)))
    space(draw!) = (fig = Figure(size = (300, 200)); ax = LScene(fig[1, 1]); draw!(ax); (fig, () -> Makie.rotate_cam!(ax.scene, 0.0, 0.7, 0.0)))
    figures = [
        "markers in a 2D axis, between a line and a text" => () -> axis() do ax
            lines!(ax, -2:2, -2:2; color = :red, linewidth = 5)
            scatter!(ax, spots; color = colors, markersize = 20)
            text!(ax, 0, 0; text = "over", fontsize = 60)
        end,
        "segments in 3D" => () -> space(ax -> linesegments!(ax, repeat(spiral; inner = 2)[2:(end - 1)]; color = repeat(colors; inner = 2)[2:(end - 1)], linewidth = 12)),
        ## Two neighbors have the same depth at their joint, so either can be on top there. With a slow change of color, that makes no difference.
        "a line with many colors in 3D" => () -> space(ax -> lines!(ax, spiral; color = 1:count, colormap = :hsv, linewidth = range(10, 14; length = count))),
        "markers that others with `transparency = true` show through" => () -> axis() do ax
            scatter!(ax, spots; color = colors, markersize = 20)
            scatter!(ax, -spots[1:(count ÷ 2)]; color = (:red, 0.3), markersize = 10, transparency = true)
        end,
        "meshes that others with `transparency = true` show through" => () -> space() do ax
            meshscatter!(ax, ball; color = colors, markersize = 0.1)
            meshscatter!(ax, -ball; color = (:red, 0.3), markersize = 0.1, transparency = true)
        end,
        "markers that others show through" => () -> axis() do ax
            scatter!(ax, spots; color = colors, markersize = 20)
            scatter!(ax, -spots[1:(count ÷ 2)]; color = (:red, 0.3), markersize = 10)
        end,
        "markers in 3D" => () -> space(ax -> scatter!(ax, ball; color = colors, markersize = 20)),
        "meshes" => () -> space(ax -> meshscatter!(ax, ball; color = colors, markersize = 0.1)),
        "meshes with a picture, a size and a rotation for each, and a part cut away" => () -> space() do ax
            meshscatter!(ax, ball; marker = Makie.uv_normal_mesh(Rect3f(Vec3f(-0.5), Vec3f(1))), color = reshape(colors[1:64], 8, 8),
                markersize = [Vec3f(0.05 + 0.05i / count) for i in 1:count], rotation = [Makie.qrotation(Vec3f(0, 0, 1), i) for i in 1:count],
                clip_planes = [Plane3f(Vec3f(1, 0, 0), -0.5)])
        end,
    ]
    ## The places where two frames differ, and both colors there. A graphics card may round a color differently in two shaders, so one step of 255 is allowed.
    differences(a, b) = [(i, a[i], b[i]) for i in CartesianIndices(a) if maximum(abs.(Int.(a[i]) .- Int.(b[i]))) > 1]
    for (name, make) in figures
        @testset "$name" begin
            (whole, move_whole), (parts, move_parts) = make(), make()
            ## With `aaa`, something shows through every line and marker, so none is hidden.
            one, other = OpenViewer(whole, typemax(Int); aaa = false), OpenViewer(parts, count - 1; aaa = false)
            @test differences(draw!(one, whole), draw!(other, parts)) == []
            draw!(other, parts)
            visible, missing = first(count_drawn(other))
            @test 0 < visible < 0.98count && missing == 0
            ## Pieces that were hidden come into sight.
            move_whole()
            move_parts()
            @test differences(draw!(one, whole), draw!(other, parts)) == []
            @test first(count_drawn(other))[2] > 0
        end
    end

    ## The graphics card allows more on the desktop, so a plot with too many would fail only in a browser.
    @testset "the computations for large plots use no more than the 8 arrays that a browser allows" begin
        for step in (ViewerCore.TESTS, ViewerCore.TESTS | ViewerCore.FINDS, ViewerCore.TESTS | ViewerCore.SORTS), kind in ViewerCore.KINDS
            ## Only markers have the last two.
            step == ViewerCore.TESTS || kind.pieces == ViewerCore.EACH_POINT || continue
            own = sum(i -> ViewerCore.added_buffer(step, i).access != ViewerCore.NO_ACCESS, 1:ViewerCore.ADDED_BUFFER_COUNT)
            attributes = kind.attributes
            ## `FINDS` runs only if all markers have the same size and rotation.
            shared = step & ViewerCore.FINDS != 0 ? (kind.roles.size, kind.roles.rotation) : ()
            @test own + sum(i -> !(i in shared) && ViewerCore.is_read(attributes[i], step), 1:length(attributes)) <= 8
        end
        kind = only(Iterators.filter(kind -> kind.pieces == ViewerCore.EACH_POINT, ViewerCore.KINDS))
        step = ViewerCore.DOTS | ViewerCore.SOME_LARGE | ViewerCore.SECOND | ViewerCore.CUT
        own = sum(i -> ViewerCore.added_buffer(step, i).access != ViewerCore.NO_ACCESS, 1:ViewerCore.ADDED_BUFFER_COUNT)
        ## The markers `FastPixel()` are never turned, and have their centers at their points.
        @test own + sum(i -> !(ViewerCore.key(kind.attributes[i]) in (ViewerCore.@name_str("rotation"), ViewerCore.@name_str("offset"))) && ViewerCore.is_read(kind.attributes[i], step), 1:length(kind.attributes)) <= 8
    end

    @testset "a segment that shows only in the last half pixel of the scene is drawn" begin
        fig, scene = pixels_scene()
        linesegments!(scene, [fill(Point2f(50, 50), count); [Point2f(104.6, 20), Point2f(104.6, 80)]]; color = :black, linewidth = 10)
        viewer = OpenViewer(fig, count ÷ 2)
        @test !is_color(draw!(viewer, fig)[100, 50], :white)
    end

    @testset "a plot in 2D whose meshes have heights is drawn whole" begin
        fig, ax = axis(ax -> meshscatter!(ax, spots; color = colors, markersize = 0.1))
        viewer = OpenViewer(fig, count)
        draw!(viewer, fig)
        @test isempty(count_drawn(viewer))
    end
end

@testset "Markers that reach into the view are drawn, wherever their points are: $name" for (name, space, options) in (
        ("a size in pixels", Axis, (; markersize = 40)),
        ("a size in the units of the data", Axis, (; markersize = Vec2f(150, 0.5), markerspace = :data)),
        ("a turn, an offset and a stroke", Axis, (; marker = :rect, markersize = Vec2f(5, 60), rotation = 0.8, marker_offset = Vec3f(50, 0, 0), strokewidth = 10)),
        ("in space", LScene, (; markersize = 40)),
        ("in space, with a size in the units of the data", LScene, (; markersize = 0.3, markerspace = :data)),
    )
    points = space == Axis ? [Point2f(i, sin(i / 50)) for i in 1:20_000] : [Point3f(cos(i / 500), sin(i / 500), i / 20_000) for i in 1:20_000]
    fig = Figure(size = (300, 200))
    ax = space(fig[1, 1])
    scatter!(ax, points; color = 1:20_000, options...)
    whole, parts = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 1000; aaa = false)
    for k in 1:6
        ## The view begins just beside a point.
        space == Axis ? limits!(ax, 1000k + 0.5, 1000k + 100, -1.2, 1.2) : update_cam!(ax.scene, Vec3f(0.6cos(k), 0.6sin(k), 0.5), Vec3f(2cos(k + 0.3), 2sin(k + 0.3), 0.5))
        expected = draw!(whole, fig)
        @test expected == draw!(parts, fig)
        @test length(unique(expected)) > 20
    end
end

@testset "Many markers look the same with only the nearest one at each place" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    count = 300_000
    wave = [Point2f(x, sin(20x) + 0.2 * sinpi(2 * mod(i * 0.618034, 1))) for (i, x) in enumerate(range(0, 1; length = count))]
    ball = [Point3f((sqrt(1 - z^2) .* sincos(2.399963 * i))..., z) for (i, z) in enumerate(range(-1, 1; length = count))]
    shades = range(0, 1; length = count)
    plane(options) = (fig = Figure(size = (300, 200)); ax = Axis(fig[1, 1]); scatter!(ax, wave; options...); (fig, k -> limits!(ax, 0.01k, 1 - 0.02k, -1.5, 1.5)))
    ## The small markers on top hide only a part of the large ones that have their centers in the same places.
    function several()
        fig, move! = plane((; color = :blue, markersize = 12))
        for (color, markersize) in ((shades, 8), (:red, 4))
            scatter!(content(fig[1, 1]), wave; color, markersize)
        end
        return fig, move!
    end
    space(options) = (fig = Figure(size = (300, 200)); ax = LScene(fig[1, 1]; show_axis = false); scatter!(ax, ball; options...); (fig, k -> Makie.rotate_cam!(ax.scene, 0.0, 0.1, 0.0)))
    @testset "$name" for (name, (fig, move!)) in (
            "sorted by x" => plane((; color = shades, markersize = 8)), "squares of one color" => plane((; marker = Rect, markersize = 12)),
            "on a ball" => space((; markersize = 8)), "several plots" => several(),
        )
        one, other = (OpenViewer(fig, fewest; aaa = false, msaa = true) for fewest in (typemax(Int), count))
        for k in 0:2
            k > 0 && move!(k)
            seen, expected = draw!(other, fig), draw!(one, fig)
            ## A marker that is left out sticks out by at most half a pixel to each side, which four samples can show.
            differ = Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected))
            @test differ < 0.001 * length(seen)
            visible, missing = first(count_drawn(other))
            @test 0 < visible < 4 * length(seen) && visible < 0.7count && missing < 0.7count
        end
    end
    ## Many tiny markers in one pixel cover more of it together than one of them does.
    @testset "$name keep all that are visible" for (name, options) in (
            "markers of several sizes" => (; markersize = 4 .+ 4 .* shades), "turned markers" => (; marker = Rect, rotation = collect(3 .* shades)),
            "tiny markers" => (; markersize = 1), "tiny squares" => (; marker = Rect, markersize = 0.5),
            "markers with a stroke" => (; strokewidth = 1, markersize = 12),
        )
        fig, _ = plane((; color = shades, options...))
        @test draw!(OpenViewer(fig, count; aaa = false), fig) == draw!(OpenViewer(fig, typemax(Int); aaa = false), fig)
    end
    @testset "mixed colors stay so: $name" for (name, colors) in ("in turn" => repeat([:red, :blue], count ÷ 2), "a rare one" => [i % 50 == 0 ? :red : :gray for i in 1:count])
        fig, _ = plane((; color = colors, markersize = 9))
        @test draw!(OpenViewer(fig, count; aaa = false), fig) == draw!(OpenViewer(fig, typemax(Int); aaa = false), fig)
    end
    ## The viewer searches for the nearest markers again only if the plot or its camera changed.
    @testset "a picture after each change is that of a new viewer" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        plot = scatter!(ax, wave; markersize = 8, color = fill(0.0f0, count), colorrange = (0, count))
        other = scatter!(ax, [Point2f(0.5, 0)]; markersize = 60, color = :red)
        viewer = OpenViewer(fig, count; aaa = false)
        settled(viewer) = (draw!(viewer, fig); draw!(viewer, fig))
        changes = [
            "nothing" => () -> nothing, "another plot moves" => () -> (other[1] = [Point2f(0.2, 0.3)]), "a zoom" => () -> limits!(ax, 0.1, 0.9, -1, 1),
            "new points" => () -> (plot[1] = reverse(wave) ./ 2), "tiny markers" => () -> (plot.markersize = 2), "large markers" => () -> (plot.markersize = 12),
            "mixed colors" => () -> (plot.color = repeat(Float32[0, count], count ÷ 2)), "a second large plot" => () -> scatter!(ax, wave ./ 3; markersize = 9),
            "another zoom" => () -> limits!(ax, 0.2, 0.8, -1, 1),
        ]
        @testset "$name" for (name, change!) in changes
            change!()
            first_picture = draw!(viewer, fig)
            @test first_picture == draw!(viewer, fig) == settled(OpenViewer(fig, count; aaa = false))
        end
        ## The size of a 5K screen needs more memory for the nearest markers than some graphics cards allow.
        @testset "a figure of $width x $height" for (width, height) in ((400, 260), (300, 200), (5120, 2880), (320, 200))
            resize!(fig, width, height)
            viewer = OpenViewer(viewer.description, viewer.core, viewer.figure, Desktop.Picture(DEVICE, width, height))
            first_picture, expected = draw!(viewer, fig), OpenViewer(fig, count; aaa = false)
            @test first_picture == draw!(viewer, fig) == settled(expected)
            Desktop.close(expected.figure)
        end
    end
    ## The nearest markers need more memory the larger the picture is, and some graphics cards allow only 128 MB in a buffer.
    @testset "a picture for a 5K screen" begin
        fig = Figure(size = (5120, 2880))
        scatter!(Axis(fig[1, 1]), wave; markersize = 20)
        viewer = OpenViewer(fig, count; aaa = false)
        draw!(viewer, fig)
        picture = draw!(viewer, fig)
        Desktop.close(viewer.figure)
        @test sum(picture .!= picture[1:1]) > 100_000
        core = ViewerCore.core_of(viewer.core)
        @test only(plot for plot in core.states[1].plots if plot.exists && plot.selection.count > 0).keeps_nearest == (ViewerCore.farthest_bytes(core, true) <= 2^27)
    end

    @testset "a marker without a color leaves the one under it" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1])
        scatter!(ax, [wave; wave]; color = [shades; fill(NaN, count)], markersize = 8)
        seen, expected = draw!(OpenViewer(fig, count; aaa = false), fig), draw!(OpenViewer(fig, typemax(Int); aaa = false), fig)
        @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.001 * length(seen)
    end
end

@testset "The markers `FastPixel()` look the same whether they are drawn as pixels or as rectangles" begin
    random = Makie.Random.Xoshiro(1)
    marker = Makie.FastPixel()
    axis(draw!) = (fig = Figure(size = (300, 200)); ax = Axis(fig[1, 1]); draw!(ax); (fig, () -> limits!(ax, 0.2, 0.7, 0.3, 0.8)))
    space(draw!) = (fig = Figure(size = (300, 200)); ax = LScene(fig[1, 1]); draw!(ax); (fig, () -> Makie.rotate_cam!(ax.scene, 0.0, 0.7, 0.0)))
    ## Now and then, the two ways round the place of a marker between two pixels in another direction.
    are_alike(one, other) = Base.count(one .!= other) < length(one) / 5000
    ways(viewer) = [plot.way for plot in ViewerCore.core_of(viewer.core).states[1].plots if plot.exists && ViewerCore.is_as_pixels(plot)]
    ## Few markers write all of their pixels, and many write one each.
    for count in (3, 3000, 100_000)
        spots, cloud, colors = rand(random, Point2f, count), randn(random, Point3f, count), rand(random, Makie.RGBf, count)
        figures = [
            "2 pixels in 2D, between a line and a text" => () -> axis() do ax
                lines!(ax, 0:1, 0:1; color = :red, linewidth = 5)
                scatter!(ax, spots; color = colors, marker, markersize = 2)
                text!(ax, 0.3, 0.4; text = "over", fontsize = 60)
            end,
            "2 pixels in 3D, through a mesh" => () -> space() do ax
                scatter!(ax, cloud; color = last.(cloud), colormap = [:blue, :orange], marker, markersize = 2)
                mesh!(ax, Rect3f(Vec3f(-1), Vec3f(2)); color = :green)
            end,
            "values without a color" => () -> space(ax -> scatter!(ax, cloud; color = last.(cloud), colorrange = (0, 1), lowclip = :transparent, marker, markersize = 2)),
            "7 pixels in 2D, two plots" => () -> axis(ax -> foreach(c -> scatter!(ax, reverse.(spots) .* c; color = colors, marker, markersize = 7), (0.9, 1))),
            "7 pixels in 3D, cut by a plane" => () -> space(ax -> scatter!(ax, cloud; color = colors, marker, markersize = 7, clip_planes = [Makie.Plane3f(Vec3f(1, 0, 0), 0.0)])),
            "different sizes in 2D" => () -> axis(ax -> scatter!(ax, spots; color = colors, marker, markersize = 1 .+ 19 .* first.(spots))),
            "sizes in the units of the data" => () -> space(ax -> scatter!(ax, cloud; color = colors, marker, markersize = 0.2, markerspace = :data)),
        ]
        @testset "$count markers, $name" for (name, make) in figures
            (fig, move) = make()
            pixels, rectangles = OpenViewer(fig, 0), OpenViewer(fig, typemax(Int))
            seen = draw!(pixels, fig)
            @test !isempty(ways(pixels)) && isempty((draw!(rectangles, fig); ways(rectangles)))
            @test are_alike(seen, draw!(rectangles, fig))
            move()
            moved = draw!(pixels, fig)
            @test are_alike(moved, draw!(rectangles, fig))
            @test moved == draw!(OpenViewer(fig, 0), fig) != seen
        end
    end

    @testset "plots of $sides pixels that share an axis change on their own" for sides in ((7, 7, 7), (2, 2, 2), (3, 7, 2))
        fig = Figure(size = (297, 203))
        ax = LScene(fig[1, 1])
        clouds = [Observable(randn(random, Point3f, 10_000)) for _ in sides]
        plots = [scatter!(ax, cloud; color, marker, markersize) for (cloud, color, markersize) in zip(clouds, (:red, :lime, :blue), sides)]
        pixels, rectangles = OpenViewer(fig, 0), OpenViewer(fig, typemax(Int))
        changes = [() -> nothing, () -> (clouds[2][] = randn(random, Point3f, 20_000)), () -> (plots[1].visible = false), () -> (plots[3].visible = false),
            () -> (plots[1].visible = true), () -> delete!(ax.scene, plots[1]), () -> (plots[2].color = :black)]
        for change! in changes
            change!()
            @test are_alike(draw!(pixels, fig), draw!(rectangles, fig))
        end
    end

    @testset "a camera without perspective changes the picture as a new viewer draws it" begin
        fig, _ = space(ax -> scatter!(ax, randn(random, Point3f, 3000); marker, markersize = 0.1, markerspace = :data))
        viewer = OpenViewer(fig, 0)
        controls = cameracontrols(only(fig.content).scene)
        for projection in (Makie.Orthographic, Makie.Perspective)
            before = draw!(viewer, fig)
            controls.settings.projectiontype[] = projection
            update_cam!(only(fig.content).scene)
            @test before != draw!(viewer, fig) == draw!(OpenViewer(fig, 0), fig)
        end
    end

    @testset "$copies times, $side pixels: each marker covers as many pixels as its size, and the later one is on top" for side in (1, 2, 3, 16, 16.4995, 25), copies in (1, 20_000)
        fig, scene = pixels_scene()
        points, names = [Point2f(20.3, 50.3), Point2f(60.7, 50.7), Point2f(61.7, 50.7)], [:red, :lime, :blue]
        ## A rotation changes nothing.
        scatter!(scene, repeat(points, copies); color = repeat(names, copies), marker, markersize = side, rotation = 0.5)
        seen = draw!(OpenViewer(fig, 0), fig)
        whole = floor(Int, side + 0.501)
        @test [count_color(seen, color) for color in names] == [whole^2, whole, whole^2]
    end

    @testset "a see-through marker has hard edges and mixes with what lies behind it" begin
        fig, scene = pixels_scene()
        scatter!(scene, [Point2f(20.3, 50.3), Point2f(22.3, 50.3)]; color = (:black, 0.5), marker, markersize = 4)
        colors = map(pixel -> pixel[1], picture(fig))
        ## Each covers 16 pixels, and 8 of them belong to both.
        @test sort([count(==(color), colors) for color in unique(colors)]) == [8, 16, 100^2 - 24]
    end
end

@testset "Circles have their size, whether they are round, wide or turned" begin
    for (size, rotation) in ((20, 0), (Vec2f(30, 10), 0), (Vec2f(30, 10), pi / 5))
        fig, scene = pixels_scene()
        scatter!(scene, [Point2f(40.3, 50.6)]; marker = Circle, markersize = size, rotation, color = :black)
        darkness = sum(pixel -> 1 - pixel[1] / 255, picture(fig))
        @test darkness ≈ pi / 4 * prod(Vec2f(size)) rtol = 0.02
    end
end

@testset "With `msaa`, a circle has its size" for size in (3, 20), x in (50, 50.3)
    fig, scene = pixels_scene()
    scatter!(scene, [x], [50]; marker = Circle, markersize = size, color = :black)
    ## Each pixel shows the mean of four samples, so the area can be a few quarters of a pixel off.
    @test sum(pixel -> 1 - pixel[1] / 255, picture(fig; msaa = true)) ≈ pi / 4 * size^2 atol = 1.5
end

@testset "A line in 3D is as wide with hard edges as with soft ones" begin
    fig = Figure(size = (300, 200))
    lines!(LScene(fig[1, 1]; show_axis = false), [Point3f(t, 0.3t, 0.2t) for t in range(0, 1; length = 2000)]; color = :black, linewidth = fill(7.0f0, 2000))
    soft, hard = (sum(pixel -> 1 - pixel[1] / 255, draw!(OpenViewer(fig, fewest), fig)) for fewest in (typemax(Int), 1000))
    @test soft ≈ hard rtol = 0.02
end

@testset "Many circles in one plot look the same as in several plots" begin
    count = 150_000
    points, colors = rand(Makie.Random.Xoshiro(1), Point2f, count), rand(Makie.Random.Xoshiro(2), RGBf, count)
    pictures = map((count, count ÷ 3)) do each
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
        lines!(ax, [0, 1], [0, 1]; color = :red, linewidth = 8)
        for part in Iterators.partition(1:count, each)
            scatter!(ax, points[part]; color = colors[part], markersize = 3)
        end
        lines!(ax, [0, 1], [1, 0]; color = :blue, linewidth = 8)
        return picture(fig)
    end
    @test ==(pictures...)
end

@testset "A plot looks the same alone and beside plots of the same type with other colors, sizes and shapes" begin
    x, colors = [15, 40, 60, 85], [RGBAf(1, 0, 0, 0.5), RGBAf(0, 1, 0, 1), RGBAf(0, 0, 1, 0.2), RGBAf(0, 0, 0, 1)]
    points = Point2f.(x, [30, 70, 45, 80])
    kinds = (
        "markers" => (
            scene -> scatter!(scene, points; color = :red, markersize = 20),
            scene -> scatter!(scene, points; color = 1:4, markersize = [10, 20, 30, 15], strokewidth = 2),
            scene -> scatter!(scene, points; color = colors, marker = [:star5, :circle, :rect, 'g'], markersize = 25),
            scene -> scatter!(scene, points; color = (:blue, 0.3), marker = :star5, markersize = 30, rotation = [0, 1, 2, 3]),
            scene -> text!(scene, 10, 40; text = "Text", fontsize = 30),
        ),
        "lines" => (
            scene -> lines!(scene, points; color = :red, linewidth = 3),
            scene -> lines!(scene, points; color = (:red, 0.4), linewidth = 12),
            scene -> lines!(scene, points; color = 1:4, linewidth = 8),
            scene -> lines!(scene, points; color = colors, linewidth = 8),
            scene -> linesegments!(scene, points; color = 1:4, linewidth = [2, 2, 9, 9]),
        ),
        "meshes" => (
            scene -> poly!(scene, Rect2f(20, 20, 50, 60); color = :red),
            scene -> band!(scene, x, [10, 20, 10, 20], [60, 80, 70, 90]; color = [1:4; 1:4]),
            scene -> image!(scene, 10 .. 90, 20 .. 80, [RGBf(i / 4, j / 4, 0) for i in 1:4, j in 1:4]; interpolate = false),
            scene -> mesh!(scene, Rect2f(20, 20, 50, 60); color = colors),
        ),
    )
    @testset "$name" for (name, plots) in kinds
        ## The figure has a scene for each plot, and only the scenes in `shown` have theirs.
        draw(shown) = begin
            fig = Figure(size = (100 * length(plots), 100))
            for i in shown
                plots[i](Scene(fig.scene; viewport = Rect2i(100 * (i - 1), 0, 100, 100), camera = campixel!))
            end
            return picture(fig)
        end
        together = draw(eachindex(plots))
        @testset "plot $i" for i in eachindex(plots)
            place = (100 * (i - 1) + 1):(100 * i)
            @test together[place, :] == draw((i,))[place, :]
        end
    end
end

@testset "A block hides the blocks before it, however near their plots are" for msaa in (false, true)
    fig = Figure(size = (100, 100))
    for (z, color) in ((0.9, :red), (-0.9, :blue))
        mesh!(LScene(fig[1, 1]; show_axis = false), [Point3f(-1, -1, z), Point3f(1, -1, z), Point3f(1, 1, z), Point3f(-1, 1, z)], [1 2 3; 1 3 4]; color, shading = NoShading)
        cam3d!(contents(fig[1, 1])[end].scene; eyeposition = Vec3f(0, 0, 4), lookat = Vec3f(0), upvector = Vec3f(0, 1, 0))
    end
    @test picture(fig; msaa)[50, 50][1:3] == (0x00, 0x00, 0xff)
end

# An Apple chip has limited room for the triangles of a frame, and saves the pixels in memory when it is full: see `ONE_PASS` in `commands.jl`. Without that memory, the frame is empty, or never finished.
Sys.isapple() && @testset "A frame shows a line of ten million points that crosses itself everywhere" begin
    random = Makie.Random.Xoshiro(1)
    scaled(v) = (v .- minimum(v)) ./ (maximum(v) - minimum(v))
    walk() = 1000 .* scaled(cumsum(randn(random, Float32, 10_000_000)))
    fig = Figure(size = (1000, 1000))
    lines!(Scene(fig.scene; camera = campixel!), walk(), walk(); color = :red)
    @test count_color(picture(fig), :red) > 10_000
end

@testset "In space, a line with `transparency = true` shows what is nearer on top, in any order of the plots" begin
    function middle(heights)
        fig = Figure(size = (100, 100))
        ax = LScene(fig[1, 1]; show_axis = false)
        for z in heights
            lines!(ax, [Point3f(-1, 0, z), Point3f(1, 0, z)]; color = z > 0 ? (:red, 0.5) : (:blue, 0.5), linewidth = 60, transparency = true)
        end
        cam3d!(ax.scene; eyeposition = Vec3f(0, 0, 4), lookat = Vec3f(0), upvector = Vec3f(0, 1, 0))
        return picture(fig)[50, 50]
    end
    red, _, blue = middle((-0.5, 0.5))
    @test red > blue && middle((0.5, -0.5)) == middle((-0.5, 0.5))
end

@testset "A plot with overdraw is in front of all others" begin
    for transparency in (false, true)
        fig, scene = pixels_scene()
        scatter!(scene, Point3f(50, 50, 0); color = :red, markersize = 40, overdraw = true, transparency)
        scatter!(scene, Point3f(50, 50, 1); color = :blue, markersize = 60)
        img = picture(fig)
        @test img[50, 50][1] > 250 && img[50, 50][3] < 5
        @test img[50, 25][3] > 250
    end
end

@testset "At its edge, a line with transparency gives a pixel the share of its color that it covers" begin
    fig, scene = pixels_scene()
    lines!(scene, [Point2f(10, 50), Point2f(90, 50)]; color = (:black, 0.5), linewidth = 7)
    darkness = sum(1 - pixel[1] / 255 for pixel in picture(fig)[50, :])
    @test darkness ≈ 0.5 * 7 atol = 0.05
end

@testset "Six axes need no more shaders than two: $Kind" for Kind in (Axis, LScene)
    count_shaders(axes) = begin
        fig = Figure(size = (900, 600))
        for i in 1:axes
            ax = Kind(fig[fldmod1(i, 3)...])
            lines!(ax, 1:20, rand(20); color = isodd(i) ? :red : (:blue, 0.5))
            lines!(ax, 1:20, rand(20); color = isodd(i) ? (:red, 0.5) : :blue)
            scatter!(ax, 1:20, rand(20); color = isodd(i) ? (1:20) : :green, marker = isodd(i) ? :circle : :star5)
        end
        viewer = OpenViewer(fig, typemax(Int))
        draw!(viewer, fig)
        core = ViewerCore.core_of(viewer.core)
        return count(entry -> entry.value != 0, core.pipelines.entries) + length(core.shared)
    end
    @test 0 < count_shaders(6) <= count_shaders(2)
end

include("hierarchy.jl")

@testset "A large line looks the same with fewer points" begin
    count = 100_000
    x = range(0, 1; length = count)
    wave = Float32.(sin.(20 .* x))
    wave[count ÷ 3], wave[count ÷ 2] = NaN, 3
    for (name, y) in ("noise" => randn(Float32, count), "a wave with a gap and a peak" => wave)
        @testset "$name" begin
            fig = Figure(size = (300, 200))
            ax = Axis(fig[1, 1])
            lines!(ax, x, y)
            one, other = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 0)
            for limits in ((0, 1, -3, 3), (0.3, 0.35, -2, 2), (0.499, 0.501, -1, 4))
                limits!(ax, limits...)
                seen, expected = draw!(other, fig), draw!(one, fig)
                ## The line may lie half a pixel beside its place, so a pixel at its edge can differ.
                differ = Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected))
                @test differ < 0.001 * length(seen)
                drawn, _ = only(count_drawn(other))
                @test 0 < drawn < count / 10
            end
        end
    end
end

@testset "A large line all over the plane looks the same, whether a frame needs all of its points or a tenth" begin
    count = 20_000
    random = Makie.Random.Xoshiro(1)
    fig = Figure(size = (300, 200))
    ax = Axis(fig[1, 1])
    lines!(ax, [Point2f(mod(i / 100, 1) + 0.05rand(random), i / count + 0.02rand(random)) for i in 1:count]; linewidth = 0.5)
    one, other = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 0)
    for (top, needs_few) in ((1, false), (0.1, true), (1, false))
        limits!(ax, 0, 1, 0, top)
        seen, expected = draw!(other, fig), draw!(one, fig)
        ## The line may lie half a pixel beside its place, so a pixel at its edge can differ.
        @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.001 * length(seen)
        @test (only(count_drawn(other))[1] < count / 2) == needs_few
    end
end

@testset "Dense 2D and 3D lines (single and multi-color) match full draw with bounded segments" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    count = 300_000
    random = Makie.Random.Xoshiro(1)
    zigzag = [Point2f(i % 100, i ÷ 100 % 97 + 3(i % 2)) for i in 0:(count - 1)]
    colors = range(0.0f0, 1.0f0; length = count)
    for (name, make) in (
        "2D single-color dense" => () -> (f = Figure(size = (200, 150)); s = Scene(f.scene; camera = campixel!); lines!(s, zigzag; linewidth = 1); f),
        "2D multi-color dense" => () -> (f = Figure(size = (200, 150)); s = Scene(f.scene; camera = campixel!); lines!(s, zigzag; color = colors, colormap = :viridis, linewidth = 1); f),
        "3D multi-color dense" => () -> (f = Figure(size = (200, 150)); ax = LScene(f[1, 1]; show_axis = false); lines!(ax, [Point3f(cos(t), sin(t), 0.1sin(7t)) for t in range(0, 600pi; length = count)]; color = colors, colormap = :plasma, linewidth = 1); f),
    )
        @testset "$name" begin
            fig = make()
            whole, parts = OpenViewer(fig, typemax(Int); aaa = false), OpenViewer(fig, 0; aaa = false)
            expected = draw!(whole, fig)
            seen = draw!(parts, fig)
            @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.02 * length(seen)
            @test draw!(parts, fig) == seen
            drawn, missing = only(count_drawn(parts))
            @test 0 < drawn < count && missing == 0
        end
    end
end

@testset "2D multi-color and 3D opaque lines simplify accurately" begin
    ## Without `aaa`, because nothing may show through what hides the others.
    count = 50_000
    x = range(0.0f0, 1.0f0; length = count)
    wave = Float32.(0.5 .+ 0.35 .* sin.(20 .* x) .+ 0.03 .* randn(Makie.Random.Xoshiro(1), Float32, count))
    rgba = [Makie.RGBAf(t, 1 - t, 0.5 + 0.5sin(10t), 1) for t in x]
    @testset "2D VALUES colormap" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
        lines!(ax, x, wave; color = wave, colormap = :viridis)
        expected, seen = draw!(OpenViewer(fig, typemax(Int); aaa = false), fig), draw!(OpenViewer(fig, 0; aaa = false), fig)
        @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.01 * length(seen)
    end
    @testset "2D RGBA colors with transparent NaN" begin
        vals = copy(wave)
        vals[count ÷ 2] = NaN32
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
        lines!(ax, x, wave; color = vals, colormap = :plasma, nan_color = :transparent)
        expected, seen = draw!(OpenViewer(fig, typemax(Int); aaa = false), fig), draw!(OpenViewer(fig, 0; aaa = false), fig)
        @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.01 * length(seen)
    end
    @testset "2D RGBA array" begin
        fig = Figure(size = (300, 200))
        ax = Axis(fig[1, 1]; limits = (0, 1, 0, 1))
        lines!(ax, x, wave; color = rgba)
        expected, seen = draw!(OpenViewer(fig, typemax(Int); aaa = false), fig), draw!(OpenViewer(fig, 0; aaa = false), fig)
        @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.01 * length(seen)
    end
    @testset "3D single-color and multi-color with mesh occlusion" begin
        spiral = [Point3f(cos(40t), sin(40t), 2t - 1) for t in x]
        for color in (:steelblue, x)
            fig = Figure(size = (300, 200))
            ax = LScene(fig[1, 1]; show_axis = false)
            lines!(ax, spiral; color, linewidth = 2)
            mesh!(ax, Rect3f(Point3f(-0.3, -0.3, -0.3), Vec3f(0.6)); color = :orange, shading = NoShading)
            expected, seen = draw!(OpenViewer(fig, typemax(Int); aaa = false), fig), draw!(OpenViewer(fig, 0; aaa = false), fig)
            @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.01 * length(seen)
        end
    end
end

@testset "Scatter direct-block mode transitions cleanly across zoom levels" begin
    count = 80_000
    pts = [Point2f(i, sin(i / 500)) for i in 1:count]
    for paired in (false, true)
        @testset "paired=$paired" begin
            fig = Figure(size = (300, 200))
            ax = Axis(fig[1, 1]; limits = (1000, 1500, -1.5, 1.5))
            paired && lines!(ax, pts; color = :steelblue)
            scatter!(ax, pts; color = :black, markersize = 6)
            whole, parts = OpenViewer(fig, typemax(Int)), OpenViewer(fig, 0)
            for lims in ((1000, 1500, -1.5, 1.5), (0, count, -1.5, 1.5), (40000, 40500, -1.5, 1.5))
                limits!(ax, lims...)
                expected = draw!(whole, fig)
                draw!(parts, fig)
                seen = draw!(parts, fig)
                @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 130, zip(seen, expected)) < 0.005 * length(seen)
            end
        end
    end
end

@testset "A figure that rests has no textures of the size of the frame, and draws the same frame again" begin
    fig = Figure(size = (400, 200))
    lines!(Axis(fig[1, 1]), cumsum(randn(Makie.Random.Xoshiro(1), 5000)))
    scatter!(LScene(fig[1, 2]), rand(Makie.Random.Xoshiro(1), Point3f, 100); color = (:blue, 0.5), transparency = true)
    viewer = OpenViewer(fig, 1000)
    (; core, figure, picture) = viewer
    alive = Set{UInt32}()
    function run!(words, arrays...)
        at = 1
        while at < length(words)
            words[at] == UInt32(ViewerCore.TEXTURE) && push!(alive, words[at + 2])
            words[at] == UInt32(ViewerCore.DROP_TEXTURE) && delete!(alive, words[at + 2])
            at += 2 + words[at + 1]
        end
        Desktop.run!(figure, picture, words, arrays...)
    end
    run!(ViewerCore.read!(core, copy(describe!(viewer.description, fig))).words, viewer.description.new_arrays)
    draw_frame!() = (run!(ViewerCore.draw!(core, 400, 200, 1.0f0).words); copy(Desktop.pixels(picture)))
    ## The first frame tells which pieces are hidden.
    draw_frame!()
    seen = draw_frame!()
    ## A click asks for the number of what it hits.
    run!(ViewerCore.draw_numbers!(core, 400, 200, 1.0f0, (1, 1, 1, 1)).words)
    @test !isempty(alive)
    run!(ViewerCore.drop_frame!(core, false).words)
    @test isempty(alive)
    @test draw_frame!() == seen
end

@testset "The core works without a graphics card and never gets a large array" begin
    function described(count)
        fig, scene = pixels_scene()
        lines!(scene, range(0, 100; length = count), rand(count))
        description = Description()
        bytes = copy(describe!(description, fig))
        core = ViewerCore.Viewer()
        ViewerCore.read!(core, bytes)
        ViewerCore.draw!(core, 100, 100, 1.0f0)
        return length(bytes), sum(Desktop.count_bytes, values(description.new_arrays))
    end
    (small, few), (large, many) = described(10), described(1_000_000)
    @test large == small
    @test many - few == 999_990 * sizeof(Point2f)
end

@testset "`ftbc` draws plots from their newest piece on, however few they have, and they look the same: $name" for (name, plot!) in (
        "an opaque line" => (ax, points) -> lines!(ax, points; linewidth = 3),
        "a line with a color for each point" => (ax, points) -> lines!(ax, points; color = 1:length(points), linewidth = 3),
        "opaque markers" => (ax, points) -> scatter!(ax, points; color = 1:length(points), markersize = 12),
        "markers that others show through" => (ax, points) -> scatter!(ax, points; color = (:red, 0.5), markersize = 12),
    )
    for count in (500, 30_000)
        fig = Figure(size = (300, 200))
        plot!(Axis(fig[1, 1]), cumsum(randn(Makie.Random.Xoshiro(1), Point2f, count)))
        off, on = (TestViewer(fig; aaa = true, ftbc) for ftbc in (false, true))
        seen = map(viewer -> draw!(viewer, fig).picture, (off, on))
        ## A pixel takes only so many pieces, so where many lie on each other the color can differ a little.
        @test Base.count(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))) > 40, zip(seen...)) < 0.001 * length(seen[1])
    end
end

@testset "The user chooses what smooths the edges of a $name" for (name, plot!) in (
        "line" => (ax, z, options) -> lines!(ax, [Point3f(-0.9, -0.5, 0), Point3f(0.2, 0.8, z), Point3f(0.9, -0.7, 0)]; linewidth = 5, options...),
        "marker" => (ax, z, options) -> scatter!(ax, [Point3f(-0.5, 0, 0), Point3f(0.5, 0.1, z)]; markersize = 40, options...),
        "mesh" => (ax, z, options) -> mesh!(ax, [Point3f(-0.9, -0.5, 0), Point3f(0.2, 0.8, z), Point3f(0.9, -0.7, 0)], [1 2 3]; shading = NoShading, options...),
    )
    for (space, z) in ((:plane, 0), (:space, 0.5)), color in (:black, (:black, 0.5))
        fig = Figure(size = (100, 100))
        ax = space == :plane ? Scene(fig.scene; viewport = Rect2i(0, 0, 100, 100), camera = Makie.campixel!) : LScene(fig[1, 1]; show_axis = false)
        space == :plane && Makie.scale!(ax, 1, 1)
        plot = plot!(ax, z, (; color))
        space == :plane && (Makie.translate!(plot, 50, 50, 0); Makie.scale!(plot, 40, 40, 1))
        ## Smooth edges have more colors than that of the plot and that of the background.
        mixed(; smoothing...) = length(unique(pixel -> (Int(pixel[1]) + 4) ÷ 8, picture(fig; (; aaa = false, gbaa = false, fxaa = false, msaa = false, smoothing...)...))) > 2
        @test !mixed()
        @test mixed(aaa = true) == (name != "mesh")
        ## Only an opaque shape saves how far its edge is.
        @test mixed(gbaa = true) == (color == :black)
        @test mixed(fxaa = true)
        @test mixed(msaa = true)
    end
end

@testset "`fxaa = false` in one plot leaves out that plot: $name" for (name, plot!) in (
        "lines!" => lines!, "scatter!" => (ax, points; options...) -> scatter!(ax, points; markersize = 40, options...), "scatterlines!" => scatterlines!)
    function colors(; options...)
        fig, scene = pixels_scene()
        plot!(scene, [Point2f(10, 25), Point2f(80, 60)]; color = :black, options...)
        ## Another plot that `fxaa` smooths, in the color of the background.
        mesh!(scene, Rect2f(90, 90, 5, 5); color = :white, shading = NoShading)
        return length(unique(picture(fig; aaa = false, gbaa = false, fxaa = true, msaa = false)))
    end
    @test colors(fxaa = false) == 2 < colors()
end

@testset "A line of a quarter of a pixel has no gaps" begin
    for space in (:plane, :space), color in (:black, (:black, 0.5)), smoothing in ((; gbaa = true), (; gbaa = false), (; gbaa = false, fxaa = false))
        fig, scene = pixels_scene()
        lines!(scene, [Point3f(5, 40.2, 0), Point3f(95, 60.4, space == :plane ? 0 : 1)]; linewidth = 0.25, color)
        seen = picture(fig; smoothing...)
        @test all(column -> any(pixel -> pixel[1] < 250, column), (view(seen, i, :) for i in 10:90))
        ## With `gbaa`, the line gives each column a quarter of its color, a bit more because it is slanted.
        ink = sum(pixel -> 1 - pixel[1] / 255, view(seen, 10:90, :)) / 81
        smoothing.gbaa && @test ink ≈ 0.25 * hypot(90, 20.2) / 90 * (color == :black ? 1 : 0.5) rtol = 0.15
    end
end

@testset "A thin line is as dark with a shader of its own as with a shared one" begin
    ## A line that is drawn with fewer points has a shader of its own.
    inks = map((2, typemax(Int))) do fewest
        fig, scene = pixels_scene()
        lines!(scene, [Point3f(5, 40.2, 0), Point3f(95, 60.4, 0)]; linewidth = 0.25, color = :black)
        sum(pixel -> 1 - pixel[1] / 255, view(draw!(OpenViewer(fig, fewest), fig), 10:90, :)) / 81
    end
    @test inks[1] ≈ inks[2] rtol = 0.05
    @test inks[2] ≈ 0.25 * hypot(90, 20.2) / 90 rtol = 0.15
end

@testset "The edges of a mesh are smooth unless `fxaa` is off" begin
    draw(; everywhere = true, options...) = begin
        fig, scene = pixels_scene()
        mesh!(scene, [Point2f(10, 10), Point2f(90, 23), Point2f(30, 90)], [1 2 3]; color = :black, options...)
        return picture(fig; gbaa = false, fxaa = everywhere)
    end
    count_mixed(seen) = count(pixel -> !is_color(pixel, :black) && !is_color(pixel, :white), seen)
    @test count_mixed(draw()) > 100
    @test count_mixed(draw(; fxaa = false)) == count_mixed(draw(; everywhere = false)) == 0
    ## Half of the pixels at an edge get darker, and the others get lighter.
    ink(seen) = sum(pixel -> 1 - pixel[1] / 255, seen)
    @test ink(draw()) ≈ ink(draw(; fxaa = false)) rtol = 0.01
    ## The edge shows by its color alone, because this red and this green are equally bright.
    fig, scene = pixels_scene()
    poly!(scene, Rect2f(0, 0, 100, 100); color = RGBf(0, 0.5, 0))
    mesh!(scene, [Point2f(10, 10), Point2f(90, 23), Point2f(30, 90)], [1 2 3]; color = RGBf(1, 0, 0))
    @test count(pixel -> 10 < pixel[1] < 245, picture(fig)) > 100
end

@testset "A line without a width leaves the edges of a mesh smooth, and the cells of a heatmap stay sharp" begin
    slope = [Point2f(10, 10), Point2f(90, 23)]
    count_mixed(plot!) = (fig_scene = pixels_scene(); plot!(fig_scene[2]); count(pixel -> !is_color(pixel, :black) && !is_color(pixel, :white), picture(fig_scene[1])))
    alone = count_mixed(scene -> mesh!(scene, [slope..., Point2f(90, 80)], [1 2 3]; color = :black))
    @test count_mixed(scene -> (mesh!(scene, [slope..., Point2f(90, 80)], [1 2 3]; color = :black); lines!(scene, slope; linewidth = 0))) == alone > 50
    @test count_mixed(scene -> band!(scene, [10, 90], [10, 23], [60, 73]; color = :black)) > 50
    @test count_mixed(scene -> heatmap!(scene, 10:20:90, 10:20:90, [Float32(isodd(i + j)) for i in 1:4, j in 1:4]; colormap = [:black, :white])) == 0
end

@testset "The edge of a mesh is smooth at every angle" begin
    ## At exactly 45 degrees, the frame has the same steps wherever the edge cuts the pixels, so nothing there tells how much it covers.
    for angle in 2:5:177
        ## A rectangle around the center covers half of the scene.
        fig, scene = pixels_scene()
        along, across = 200 .* reverse(sincosd(angle)), 200 .* (-sind(angle), cosd(angle))
        mesh!(scene, [Point2f(50.2, 50.3) .+ p for p in (along, .-along, .-along .+ across, along .+ across)], [1 2 3; 1 3 4]; color = :black)
        ## The exact picture: the mean of 8 x 8 pixels.
        off = (; gbaa = false, fxaa = false)
        large = picture(fig; px = 8, off...)
        exact = [sum(pixel -> pixel[1] / 255, @view large[8i-7:8i, 8j-7:8j]) / 64 for i in 1:100, j in 1:100]
        at_edge = [p for p in CartesianIndices((3:98, 3:98)) if 0.01 < exact[p] < 0.99]
        differs(seen) = sqrt(sum(p -> (seen[p][1] / 255 - exact[p])^2, at_edge) / length(at_edge))
        @test differs(picture(fig; off..., gbaa = true)) < differs(picture(fig; off...)) / 2
        @test differs(picture(fig; off..., fxaa = true)) < differs(picture(fig; off...)) / 2
    end
end

@testset "A line above markers at several heights stays above them, whatever smooths their edges" for aaa in (true, false)
    fig, scene = pixels_scene()
    scatter!(scene, [Point3f(x, 50, -isodd(i)) for (i, x) in enumerate(10:10:90)]; color = 1:9, markersize = 30)
    lines!(scene, [0, 100], [50, 50]; color = :red, linewidth = 6)
    frame = picture(fig; aaa)
    @test all(x -> is_color(frame[x, 50], :red), 10:10:90)
end

@testset "A bar keeps its sharp corners" begin
    fig, scene = pixels_scene()
    poly!(scene, Rect2f(20, 30, 40, 50); color = :blue)
    seen = picture(fig)
    @test count_color(seen, :blue) == 40 * 50
    @test count_color(seen, :white) == 100 * 100 - 40 * 50
end

@testset "No background shows between the contents of an axis and its frame" begin
    fig = Figure(size = (200, 200))
    ax = Axis(fig[1, 1]; spinewidth = 2.5)
    heatmap!(ax, zeros(2, 2); colormap = [:black, :black], colorrange = (0, 1))
    seen = picture(fig)
    middle = [pixel[1] for pixel in seen[:, 100]]
    dark = findall(<(20), middle)
    @test length(dark) > 100
    @test all(<(20), middle[first(dark):last(dark)])
end

@testset "The pixels of a heatmap are not smoothed" begin
    ## The background of the axis is a polygon, whose edges are smoothed.
    fig = Figure(size = (200, 200))
    heatmap!(Axis(fig[1, 1]), [isodd(i * j) for i in 1:50, j in 1:50])
    @test picture(fig) == picture(fig; fxaa = false)
end

@testset "In 3D, a line in front of a surface looks the same whichever is drawn first" begin
    draws = (ax -> lines!(ax, [Point3f(1, -1, -1), Point3f(1, 1, 0.7)]; color = :black, linewidth = 6),
        ax -> mesh!(ax, Rect3f(Point3f(-1), Vec3f(1.5)); color = :red))
    pictures = map((draws, reverse(draws))) do draws
        fig = Figure(size = (200, 200))
        ax = LScene(fig[1, 1]; show_axis = false)
        foreach(draw! -> draw!(ax), draws)
        cam3d!(ax.scene; eyeposition = Vec3f(5, 1, 2), lookat = Vec3f(0), center = false)
        picture(fig)
    end
    ## A pixel that the line covers to 99 % counts as full, which leaves out up to 3 of 255 of what is behind.
    @test maximum(((a, b),) -> maximum(abs.(Int.(a) .- Int.(b))), zip(pictures...)) <= 3
end

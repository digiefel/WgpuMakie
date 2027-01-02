# Which plot of a figure gets which shader, and the colors of pixels.
using WebGPU
using WgpuMakie: Animation, Shader, Shaders, Transition

# Each pixel with a function of its color, in Julia.
painted(paint, picture) = map(pixel -> round.(UInt8, clamp.(255 .* paint(pixel ./ 255), 0, 255)), picture)
red_and_blue_change_places(now, i) = Vec4f(now.color[3], now.color[2], now.color[1], now.color[4])
grows_dark(now, moment, i) = Vec4f(now.color[1] * (1 - moment * now.darkness), now.color[2], now.color[3], now.color[4])
after_a_second(now, i) = Vec4f(now.color[1], min(now.time, 1), now.color[3], now.color[4])
left_half(now, i) = Vec4f(now.color[1], now.color[2], now.color[3], now.within[1] < 0 ? now.color[4] : 0)
left_is_green(now, i) = now.place[1] < 0 ? Vec4f(0, 1, 0, now.color[4]) : now.color
nearly(a, b) = all(((x, y),) -> maximum(abs.(Int.(x) .- Int.(y))) <= 2, zip(a, b))

@testset "Which plot gets which shader" begin
    fig = Figure()
    ax = Axis(fig[1, 1]; title = "A title")
    dots, line, both, label = scatter!(ax, 1:3, 1:3; label = "dots"), lines!(ax, 1:3), scatterlines!(ax, 1:3), text!(ax, 1, 1; text = "A text")
    legend = axislegend(ax)
    chosen(entries...) = Dict(WgpuMakie.choose_shaders(Shader(entries...), fig))
    (; Fade, Shrink, Melt, Write) = (; Shaders.Fade, Shaders.Shrink, Shaders.Melt, Shaders.Write)

    markers = chosen(Scatter => Fade)
    @test Set(keys(markers)) == Set([dots, both.plots[findfirst(part -> part isa Scatter, both.plots)]])

    ## The title and the label of the legend are texts too, and the labels of the ticks fade as always.
    texts = chosen(Makie.Text => Write)
    @test haskey(texts, label)
    @test all(plot -> haskey(texts, plot), (ax.elements[:title], first(filter(child -> first(child.plots) isa Makie.Text, legend.scene.children)).plots[1]))
    @test !haskey(texts, line)
    @test !any(axis -> haskey(texts, axis.elements[:ticklabels]), (ax.xaxis, ax.yaxis))

    ## The plot itself, then the block, the type and the default.
    @test chosen(Fade, dots => Shrink, Scatter => Write, ax => Melt)[dots] === Shrink
    @test chosen(Fade, Scatter => Write, ax => Melt)[dots] === Melt
    @test chosen(Fade, Scatter => Write)[dots] === Write
    @test chosen(Fade, Scatter => Write)[line] === Fade
    @test chosen(ScatterLines => Write, Scatter => Shrink, both => Fade)[both.plots[1]] === Fade
    @test haskey(chosen(ax => Write), ax.xaxis.elements[:ticklabels])

    ## Functions of one's own don't move the title, unless they are for texts.
    paint = Animation(pixels = red_and_blue_change_places)
    @test haskey(chosen(Fade), ax.elements[:title]) && !haskey(chosen(paint), ax.elements[:title]) && haskey(chosen(paint), dots)
    @test haskey(chosen(Makie.Text => paint), ax.elements[:title])
    ## Nor the rectangle of a zoom.
    @test isempty(intersect(keys(chosen(paint)), only(ax.scene.children).plots))

    other = lines(1:3).plot
    @test_throws ArgumentError WgpuMakie.play!(() -> nothing, fig, Shader(other => Fade))
    @test_throws ArgumentError Shader(Scatter => Fade, Lines => Animation(pixels = red_and_blue_change_places))
    @test_throws ArgumentError Shader(:scatter => Fade)
    @test_throws ArgumentError WgpuMakie.play!(fig, Fade)
    @test_throws ArgumentError WgpuMakie.play!(() -> nothing, fig, Animation(pixels = red_and_blue_change_places))

    ## The change can remove the plot of an entry.
    @test WgpuMakie.play!(() -> (delete!(ax, line); :removed), fig, Shader(line => Fade)) === :removed
end

@testset "A function knows the place of a pixel in its scene" begin
    ## Large plots are drawn on a texture first.
    for count in (100, 25_000)
        fig = Figure(size = (300, 200))
        scene = Scene(fig.scene; viewport = Rect2i(150, 50, 100, 100), camera = campixel!)
        scatter!(scene, [Point2f(100mod(0.754877f0 * i, 1), 100mod(0.56984f0 * i, 1)) for i in 1:count]; color = (:red, 0.5), markersize = count == 100 ? 30 : 6)
        WgpuMakie.play!(fig, Animation(pixels = left_is_green))
        pixels = picture(fig)
        is_green(x) = all(y -> pixels[x, y][2] > pixels[x, y][1], 60:140)
        @test all(is_green, 160:195)
        @test !any(is_green, 205:240)
    end
end

@testset "A function gives the pixels their colors" begin
    ## Each kind of plot that has a shader of its own. Opaque markers and lines have hard edges, and soft ones with a function, whose colors can
    ## be see-through. So those here are a little see-through from the start.
    flat(add!) = (fig = Figure(size = (200, 200)); (fig, add!(Scene(fig.scene; viewport = Rect2i(0, 0, 200, 200), camera = campixel!))))
    deep(add!) = (fig = Figure(size = (200, 200)); (fig, add!(LScene(fig[1, 1]; show_axis = false))))
    x = range(-1, 1; length = 15)
    kinds = (
        "markers" => flat(scene -> scatter!(scene, [50, 120], [50, 120]; markersize = 50, color = [(:red, 0.999), (:orange, 0.999)])),
        "a text" => flat(scene -> text!(scene, 20, 80; text = "Text", fontsize = 70, color = :red)),
        "a line" => flat(scene -> lines!(scene, [20, 100, 180], [20, 180, 20]; linewidth = 15, color = (:red, 0.999))),
        "a heatmap" => flat(scene -> heatmap!(scene, 0:50:200, 0:50:200, rand(4, 4))),
        "a polygon" => flat(scene -> mesh!(scene, Rect2f(20, 20, 100, 100); color = :red)),
        "a mesh in space" => deep(scene -> mesh!(scene, Sphere(Point3f(0), 1.0f0); color = :red)),
        "a volume" => deep(scene -> volume!(scene, -1 .. 1, -1 .. 1, -1 .. 1, [exp(-3(a^2 + b^2 + c^2)) for a in x, b in x, c in x]; algorithm = :mip)),
        "voxels" => deep(scene -> voxels!(scene, -1 .. 1, -1 .. 1, -1 .. 1, rand(4, 4, 4))),
    )
    @testset "$name" for (name, (fig, _)) in kinds
        ## `smooth.wgsl` mixes pixels at edges after the function gave them their colors.
        before = copy(picture(fig; gbaa = false, fxaa = false))
        animation = WgpuMakie.play!(fig, Animation(pixels = red_and_blue_change_places))
        after = copy(picture(fig; gbaa = false, fxaa = false))
        @test after != before
        @test nearly(after, painted(color -> (color[3], color[2], color[1], color[4]), before))
        close(animation)
        @test picture(fig; gbaa = false, fxaa = false) == before
    end

    @testset "Many markers `FastPixel()`" begin
        places = [Point2f(50 + x, 50 + y) for _ in 1:30 for x in 0:99 for y in 0:99]
        fig, _ = flat(scene -> scatter!(scene, places; marker = Makie.FastPixel(), markersize = 2, color = :red))
        before = copy(picture(fig))
        animation = WgpuMakie.play!(fig, Animation(pixels = red_and_blue_change_places))
        @test is_color(picture(fig)[100, 100], :blue)
        close(animation)
        @test is_color(before[100, 100], :red) && picture(fig) == before
    end

    @testset "The place within a marker" begin
        fig, _ = kinds[1][2]
        whole = copy(picture(fig))
        animation = WgpuMakie.play!(fig, Shader(Scatter => Animation(pixels = left_half)))
        half = copy(picture(fig))
        ## `picture[x, y]` counts from the left and the top, and the first marker is around x = 50.
        @test half[30:48, 150] == whole[30:48, 150]
        @test all(pixel -> is_color(pixel, :white), half[52:75, 150])
        close(animation)
    end

    @testset "The time since the start" begin
        fig, _ = flat(scene -> mesh!(scene, Rect2f(0, 0, 200, 200); color = :black, shading = NoShading))
        WgpuMakie.play!(fig, Animation(pixels = after_a_second))
        player = Player(fig)
        @test [see(player, time)[100, 100][2] for time in (7, 7.5, 9)] == [0x00, 0x80, 0xff]
    end

    @testset "The moment of a transition, and a parameter that changes" begin
        fig, plot = flat(scene -> mesh!(scene, Rect2f(0, 0, 200, 200); color = :white, shading = NoShading))
        player, darkness = Player(fig), Observable(1.0)
        play!(player) do
            WgpuMakie.set_transitions!(fig, Shader(plot => Transition(pixels = grows_dark, parameters = (; darkness))))
        end
        see(player, 0), see(player, 0)
        @test see(player, 0.5)[100, 100][1] in 0x7f:0x80
        darkness[] = 0.5
        tell!(player)
        @test see(player, 0.5)[100, 100][1] in 0xbf:0xc0
        @test see(player, 1.1)[100, 100][1] == 0xff
    end
end

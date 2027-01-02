# Every primitive of Makie in one figure. A primitive is a plot function that the backend draws itself; Makie composes all its other
# plots, such as `barplot!`, `contour!` and `violin!`, from these eleven.
using WgpuMakie

fig = Figure(size = (1500, 720))
flat, solid = GridLayout(fig[1, 1]), GridLayout(fig[2, 1])
rowsize!(fig.layout, 2, Relative(0.55))

# 2D
x = range(0, 4π; length = 200)
ax = Axis(flat[1, 1]; title = "lines!")
foreach(k -> lines!(ax, x, sin.(x .+ k) .+ k; color = x, linewidth = 3), 0:3)

angles = range(0, 2π; length = 49)[1:48]
ax = Axis(flat[1, 2]; title = "linesegments!", aspect = DataAspect())
linesegments!(ax, [r * Point2f(cos(a), sin(a)) for a in angles for r in (0.4, 0.7 + 0.3 * sin(5a))]; color = repeat(angles; inner = 2), colormap = :hsv, linewidth = 3)

markers = [:circle, :rect, :utriangle, :star5, :cross, :hexagon, 'λ', :diamond]
ax = Axis(flat[1, 3]; title = "scatter!")
scatter!(ax, [Point2f(i, j) for i in 1:8 for j in 1:5]; marker = repeat(markers; inner = 5), color = 1:40, markersize = repeat(8:5:28, 8))

ax = Axis(flat[1, 4]; title = "text!", limits = (-1, 1, -1, 1))
text!(ax, 0, 0.55; text = "plain text", align = (:center, :center), fontsize = 24)
text!(ax, 0, 0; text = rich("rich ", rich("text"; color = :crimson, font = :bold), superscript("2")), align = (:center, :center), fontsize = 28)
text!(ax, 0, -0.6; text = L"\int_0^\infty e^{-x^2} dx = \frac{\sqrt{\pi}}{2}", align = (:center, :center), fontsize = 22)

wave(x, y) = sin(3x) * cos(2y) + 0.5 * sin(5 * hypot(x, y))
ax = Axis(flat[1, 5]; title = "heatmap!")
heatmap!(ax, cumsum(0.1:0.1:3), cumsum(0.1:0.1:3), (x, y) -> wave(x / 15, y / 15))

ax = Axis(flat[1, 6]; title = "image!", aspect = DataAspect())
image!(ax, [RGBf(i / 128, j / 128, 0.5 + 0.5 * sin(i * j / 800)) for i in 1:128, j in 1:128])

# 3D
ball = Makie.normal_mesh(Makie.Tesselation(Sphere(Point3f(0), 1.0f0), 64))
mesh!(LScene(solid[2, 1]; show_axis = false), ball; color = [p[3] + 0.2 * sin(8 * p[1]) for p in Makie.coordinates(ball)], colormap = :thermal)

surface!(LScene(solid[2, 2]; show_axis = false), -2 .. 2, -2 .. 2, [0.5 * wave(x, y) for x in range(-2, 2; length = 200), y in range(-2, 2; length = 200)])

helix = [Point3f(cos(t), sin(t), t / 8 - 1) for t in range(0, 16; length = 60)]
arrow = [Vec3f(-sin(t), cos(t), 0.2) for t in range(0, 16; length = 60)]
meshscatter!(LScene(solid[2, 3]; show_axis = false), helix; marker = Rect3f(Vec3f(-0.5), Vec3f(1)), markersize = Vec3f(0.12, 0.12, 0.22), rotation = arrow, color = 1:60, colormap = :turbo)

grid = range(-3, 3; length = 64)
cloud = [exp(-(hypot(x, y) - 1.7)^2 * 4 - 4z^2) + exp(-2 * (x^2 + y^2 + z^2)) for x in grid, y in grid, z in grid]
volume!(LScene(solid[2, 4]; show_axis = false), -1 .. 1, -1 .. 1, -1 .. 1, cloud; algorithm = :absorption, absorption = 25, colormap = [(c, a) for (c, a) in zip(Makie.to_colormap(:plasma), range(0, 1; length = 256) .^ 1.5)])

hill = [z <= 5 + 4 * sin(x / 4) * cos(y / 5) ? Float32(z) : NaN32 for x in 1:24, y in 1:24, z in 1:12]
voxels!(LScene(solid[2, 5]; show_axis = false), hill; colormap = :terrain, gap = 0.08)

for (k, name) in enumerate(["mesh!", "surface!", "meshscatter!", "volume!", "voxels!"])
    Label(solid[1, k], name; font = :bold, tellwidth = false)
end
rowgap!(solid, 4)
# Move the cameras back a little, so that each plot fits in its column.
for block in contents(solid)
    block isa LScene || continue
    center!(block.scene)
    block.scene.camera_controls.settings.center[] = false
    zoom!(block.scene, 1.2)
end

screen = display(fig; title = "Every primitive of Makie")

isinteractive() || wait(screen)

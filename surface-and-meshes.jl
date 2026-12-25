# A surface, a sphere and a ring of twelve small spheres in one 3D scene.
using WgpuMakie

set_theme!(theme_dark(); backgroundcolor = "#0b0b0e")

fig = Figure(size = (900, 650), figure_padding = 0)
ax = LScene(fig[1, 1])

xs = range(-3, 3; length = 60)
ys = range(-3, 3; length = 60)
zs = [sin(x) * cos(y) * exp(-0.1 * (x^2 + y^2)) for x in xs, y in ys]
surface!(ax, xs, ys, zs; colormap = :plasma, shading = true)

sphere = Sphere(Point3f(0, 0, 1.3), 0.45f0)
mesh!(ax, sphere; color = :steelblue, shading = true)

pts = [Point3f(2.2 * cos(t), 2.2 * sin(t), 0.8 + 0.3 * sin(2t)) for t in range(0, 2π; length = 13)[1:12]]
meshscatter!(ax, pts; markersize = 0.18, color = 1:length(pts), colormap = :turbo)

update_cam!(ax.scene, Vec3f(5.6, 4.7, 4.3), Vec3f(0))
display(fig)

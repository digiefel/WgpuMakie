# The README 3D transparency figure: a translucent trefoil knot nested inside a crystal-clear
# toroidal glass shell on the left, and three interleaved translucent Borromean rings on the
# right, all depth-sorted on the GPU.

using WgpuMakie, LinearAlgebra

# A torus-like ring with elliptical cross-section, optionally with its coordinates permuted.
function ring(a, b, rt; perm = (1, 2, 3), nu = 140, nv = 40)
    u = range(0, 2π; length = nu)
    v = range(0, 2π; length = nv)
    tx, ty = -a .* sin.(u), b .* cos.(u)
    len = hypot.(tx, ty)
    nx, ny = ty ./ len, -tx ./ len
    coords = (
        a .* cos.(u) .+ rt .* nx .* cos.(v)',
        b .* sin.(u) .+ rt .* ny .* cos.(v)',
        fill(0.0, nu) .+ rt .* sin.(v)',
    )
    return coords[perm[1]], coords[perm[2]], coords[perm[3]]
end

# A tube around a closed 3D curve.
function tube(curve, radius; nu = 220, nv = 32)
    n = length(curve)
    v = range(0, 2π; length = nv)
    X = Matrix{Float32}(undef, n, nv)
    Y = Matrix{Float32}(undef, n, nv)
    Z = Matrix{Float32}(undef, n, nv)
    up = Vec3f(0, 0, 1)
    for i in 1:n
        prev = curve[mod1(i - 1, n)]
        next = curve[mod1(i + 1, n)]
        tangent = normalize(Vec3f(next) - Vec3f(prev))
        normal = normalize(cross(tangent, up))
        binormal = normalize(cross(tangent, normal))
        center = Vec3f(curve[i])
        for (j, θ) in enumerate(v)
            p = center + radius * (cos(θ) * normal + sin(θ) * binormal)
            X[i, j], Y[i, j], Z[i, j] = p
        end
    end
    return X, Y, Z
end

fig = Figure(size = (1200, 560), figure_padding = (20, 20, 40, 20))

# Left: a trefoil knot inside a toroidal glass shell.
ax1 = LScene(fig[1, 1]; show_axis = false)
t = range(0, 2π; length = 240)
knot_radius = 1.75f0 .+ cos.(3.0f0 .* t)
knot = Point3f.(knot_radius .* cos.(2.0f0 .* t), knot_radius .* sin.(2.0f0 .* t), 0.7f0 .* sin.(3.0f0 .* t))
KX, KY, KZ = tube(knot, 0.30f0)
cmap = Makie.to_colormap(:viridis)
knot_colors = [begin c = cmap[clamp(round(Int, 1 + (i - 1) / 239 * (length(cmap) - 1)), 1, length(cmap))]; RGBAf(c.r, c.g, c.b, 0.62f0) end for i in 1:240, _ in 1:32]
surface!(ax1, KX, KY, KZ; color = knot_colors, shading = true, specular = Vec3f(0.35), shininess = 32f0)

# Outer torus glass shell, translucent so the knot shows cleanly through it.
TX, TY, TZ = ring(3.15, 2.3, 1.05; nu = 160, nv = 48)
surface!(ax1, TX, TY, TZ; color = fill(RGBAf(0.62, 0.70, 0.80, 0.16), size(TX)), shading = true,
    specular = Vec3f(0.25), shininess = 28f0)

# Right: three interlocking translucent Borromean rings.
ax2 = LScene(fig[1, 2]; show_axis = false)
colors = (RGBAf(0.12, 0.42, 0.90, 0.62), RGBAf(0.90, 0.34, 0.14, 0.62), RGBAf(0.06, 0.64, 0.52, 0.62))
for (perm, col) in zip(((1, 2, 3), (3, 1, 2), (2, 3, 1)), colors)
    X, Y, Z = ring(1.65, 0.78, 0.21; perm)
    surface!(ax2, X, Y, Z; color = fill(col, size(X)), shading = true, specular = Vec3f(0.45), shininess = 36f0)
end

Label(fig[2, 1], "Nested translucent surfaces (trefoil knot inside a torus)"; fontsize = 16, color = :gray35)
Label(fig[2, 2], "Three interleaved translucent surfaces (Borromean rings)"; fontsize = 16, color = :gray35)

screen = display(fig; title = "WgpuMakie — 3D transparency")
isinteractive() || wait(screen)

# Save the web pages that `saved.mjs` opens in a browser, and the pictures that they have to show:
#
#     julia --project=. test/web/saved.jl <folder>
using WgpuMakie, Random

const FOLDER = mkpath(ARGS[1])
page(name, fig; settings...) = save(joinpath(FOLDER, "$name.html"), fig; settings...)
picture(name, fig) = save(joinpath(FOLDER, "$name.png"), fig; update = false, px_per_unit = 1)

let fig = Figure(size = (400, 300), backgroundcolor = :linen)
    ax = Axis(fig[1, 1]; title = "Dashes and letters", xlabel = "time (s)")
    lines!(ax, 0:0.1:10, sin; linestyle = :dash, linewidth = 3, label = "a wave")
    scatter!(ax, 0:10, cos.(0:10); color = 0:10, markersize = 20)
    axislegend(ax)
    page("flat", fig; title = "1 < 2 & \"more\"")
    picture("flat", fig)
end

# Two scenes that the reader can turn. `saved.mjs` drags each by 100 pixels to the right and 40 down.
let fig = Figure(size = (600, 300)), r = range(-2, 2; length = 40)
    ground, balls = LScene(fig[1, 1]), LScene(fig[1, 2]; show_axis = false)
    surface!(ground, r, r, [exp(-x^2 - y^2) for x in r, y in r])
    meshscatter!(balls, randn(Xoshiro(1), Point3f, 50); markersize = 0.2, color = 1:50)
    page("space", fig)
    picture("space", fig)
    for (; scene) in (ground, balls)
        rotate_cam!(scene, Vec3d(-0.008 * 40, -0.008 * 100, 0))
        Makie.update_cam!(scene, cameracontrols(scene))
    end
    picture("space-turned", fig)
end

# Points that a shader moves to the right.
let fig = Figure(size = (400, 300))
    plot = scatter!(Axis(fig[1, 1]; limits = (0, 1, 0, 1)), rand(Xoshiro(1), Point2f, 1000))
    WgpuMakie.animate!(plot, WgpuMakie.Shader("""
        @group(0) @binding(0) var<uniform> parameters: array<vec4<u32>, 1>;
        @group(0) @binding(1) var<storage, read> positions: array<vec2<f32>>;
        @group(0) @binding(2) var<storage, read_write> next: array<vec2<f32>>;
        @compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3<u32>) {
          if (id.x < parameters[0].x) { next[id.x] = fract(positions[id.x] + vec2(0.01, 0.0)); }
        }""", [:positions], [:positions]))
    page("animation", fig)
end

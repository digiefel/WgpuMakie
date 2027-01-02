# The README transition figure: a golden wavefront sweeps left to right across noisy slategray
# points, gliding them into a royalblue sine curve while the title melts from Measured into Fitted.

using WgpuMakie, WebGPU
using WgpuMakie: Shader, Shaders, Transition, play!

# A wavefront sweeps left to right: each marker glides into place
# while a warm highlight passes across it.
wave(moment, i, n) = clamp((moment - 0.45f0 * Float32(i - 1) / Float32(n - 1)) / 0.55f0, 0.0f0, 1.0f0)

function sweep(before, after, moment, i)
    t = wave(moment, i, length(before.positions))
    s = t * t * (3 - 2t)
    from, to = before.positions[i], after.positions[i]
    return (; positions = (1 - s) * from + s * to + Vec3f(0, 0.08f0 * sinpi(s), 0))
end

function highlight(now, moment, i)
    t = wave(moment, i, now.count)
    r2 = now.within[1]^2 + now.within[2]^2
    glow = sinpi(t) * max(1 - r2, 0.0f0)
    gold = Vec4f(1.0f0, 0.72f0, 0.18f0, now.color[4])
    return (1 - glow) * now.color + glow * gold
end

x = range(0, 10; length = 45)
measured = sin.(x) .+ 0.35 .* randn(length(x))
fig = Figure(size = (300, 225))
ax = Axis(fig[1, 1]; title = "Measured", limits = (-0.5, 10.5, -1.8, 1.8))
points = scatter!(ax, x, measured; markersize = 8, color = :slategray)
screen = display(fig; title = "WgpuMakie — transition wavefront", toolbar = false)

shader = Shader(
    Makie.Text => Shaders.Melt,
    points => Transition(elements = sweep, pixels = highlight, parameters = (; count = length(x))),
)

# Play back and forth until the window closes.
@async begin
    while isopen(screen)
        sleep(1.0)
        play!(fig, shader; duration = 1.2) do
            points[2] = sin.(x)
            points.color = :royalblue
            ax.title = "Fitted"
        end
        sleep(2.2)
        isopen(screen) || break
        play!(fig, shader; duration = 1.2) do
            points[2] = measured
            points.color = :slategray
            ax.title = "Measured"
        end
        sleep(1.2)
    end
end

isinteractive() || wait(screen)

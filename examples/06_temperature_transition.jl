# Compare two temperature measurements on a plate. The fixed color scale makes
# the warming easy to see; WgpuMakie interpolates the heatmap on the GPU.

using WgpuMakie
using WgpuMakie: Shader, play!

x = range(-2.0f0, 2.0f0; length = 240)
y = range(-1.5f0, 1.5f0; length = 180)

# Two illustrative measurements, in °C, before and after a heater is switched on.
cool = [20.0f0 + 1.5f0 * exp(-((xx + 0.8f0)^2 + yy^2)) for xx in x, yy in y]
warm = [cool[i, j] + 45.0f0 * exp(-((xx - 0.3f0)^2 / 0.5f0 + (yy + 0.1f0)^2 / 0.35f0))
        for (i, xx) in enumerate(x), (j, yy) in enumerate(y)]

fig = Figure(size = (850, 560))
ax = Axis(fig[1, 1]; title = "Temperature of a plate · heater off and on", xlabel = "x (cm)", ylabel = "y (cm)", aspect = DataAspect())
temperature = heatmap!(ax, x, y, cool; colormap = :inferno, colorrange = (20, 70))
Colorbar(fig[1, 2], temperature; label = "Temperature (°C)")
screen = display(fig; title = "WgpuMakie — temperature transition", toolbar = false)

# Interpolate the same heatmap between measurements without sending intermediate
# frames from Julia. Switch back to make the example repeat while the window is open.
@async while isopen(screen)
    sleep(1.0)
    play!(fig, Shader(); duration = 2.0) do
        temperature[3] = warm
    end
    sleep(3.0)
    isopen(screen) || break
    play!(fig, Shader(); duration = 2.0) do
        temperature[3] = cool
    end
    sleep(3.0)
end

isinteractive() || wait(screen)

# A window that compares plots in which only the nearest marker at each place is drawn with the same plots with every marker drawn.
# Run it with `julia --project=. look.jl`.
using WgpuMakie, WgpuMakie.Makie
WgpuMakie.activate!(viewer = :julia)

# A noisy measurement over time.
signal(count, noise) = [Point2f(x, sin(12x) + noise * (rand() - 0.5) + noise * 0.1f0 * randn()) for x in range(0, 1; length = count)]

normal, extreme = signal(300_000, 0.3), signal(1_000_000, 0.3)
fig = Figure(size = (1400, 900))
axes = map(enumerate((("Normal: 300,000 points, size 5", normal, 5), ("Extreme: 1,000,000 points, size 9", extreme, 9)))) do (column, (title, points, size))
    now = Axis(fig[1, column]; title = "$title\nNow")
    every = Axis(fig[2, column]; title = "Every marker drawn")
    scatter!(now, points; markersize = size)
    ## With a size for each marker, the viewer draws them all.
    scatter!(every, points; markersize = fill(Float32(size), length(points)))
    linkaxes!(now, every)
    now
end
controls = fig[3, 1:2] = GridLayout(tellwidth = false)
moves = Toggle(controls[1, 1]; active = true)
Label(controls[1, 2], "Zoom slowly in and out. Turn it off to zoom and pan by hand: the two plots of a column move together.")

window = display(fig)
seconds = 0.0
last_time = time()
while isopen(window)
    global seconds, last_time
    step = time() - last_time
    last_time = time()
    if moves.active[]
        seconds += min(step, 0.1)
        ## Between the whole signal and a thirtieth of it, in 40 seconds and back.
        width = 1.1 * 30^(-(1 - cospi(seconds / 40)) / 2)
        height = 3.0 * width^0.6
        for axis in axes
            limits!(axis, 0.13 - 0.13 * width - 0.02width, 0.13 + 0.87 * width, 1 - height / 1.5, 1 + height / 3)
        end
    end
    sleep(1 / 60)
end

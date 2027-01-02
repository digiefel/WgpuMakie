# The Julia side of `live.mjs`: a figure in a browser. The two talk in lines, each with a letter and, for bytes, their base64 text.
using WgpuMakie, Base64

fig = Figure(size = (600, 450))
ax = Axis(fig[1, 1]; title = "In a browser")
y = Observable([1.0, 3, 2])
scatter!(ax, 1:3, y; markersize = 40, color = :red)
pressed = String[]
on(event -> event.action == Keyboard.press && push!(pressed, string(event.key)), events(fig).keyboardbutton)
on(character -> push!(pressed, "typed-$character"), events(fig).unicode_input)

say(letter, text = "") = (println(stdout, letter, text); flush(stdout))
send(bytes) = say('M', base64encode(bytes))
screen = display(WgpuMakie.Screen(send; transition = 8), fig)
for line in eachline(stdin)
    letter, text = line[1], line[2:end]
    letter == 'E' && WgpuMakie.receive!(screen, base64decode(text))
    letter == 'C' && WgpuMakie.confirm!(screen, parse(Int, text))
    letter == 'Y' && (y[] = parse.(Float64, split(text)))
    if letter == 'T'
        value, duration = parse.(Float64, split(text))
        WgpuMakie.play!(() -> y[] = [3, value, 1], fig; duration)
    end
    if letter == 'N'
        ## The next figure, with the marker in the middle at another place.
        limits = ax.finallimits[]
        global fig = Figure(size = (600, 450))
        global ax = Axis(fig[1, 1]; title = "The next figure")
        scatter!(ax, 1:3, [3, parse(Float64, text), 1]; markersize = 40, color = :red)
        limits!(ax, limits)
        display(screen, fig)
    end
    if letter == 'F'
        global fig = Figure(size = (600, 450))
        global box = Textbox(fig[1, 1]; width = 300)
        display(screen, fig)
    end
    letter == 'B' && say('S', join((minimum(box.layoutobservables.computedbbox[])..., box.focused[], "[$(box.displayed_string[])]"), ' '))
    if letter == 'S'
        limits, place = ax.finallimits[], Makie.shift_project(ax.scene, Point2f(2, 3))
        found, piece = pick(fig.scene, place)
        say('S', join((size(fig.scene)..., limits.origin..., limits.widths..., events(fig).mouseposition[]..., place..., length(fig.scene.children) > 0 && found isa Scatter ? piece : 0, join(pressed, ',')), ' '))
    end
    letter == 'P' && WgpuMakie.save(text, fig; px_per_unit = 1)
    letter == 'Q' && break
end
close(screen)

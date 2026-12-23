# # The frame rate of a window
#
# With `display(fig; fps = true)`, the lower right corner of a window says how many pictures it drew in the last second, such as
# `60 FPS`. A window draws only when something changes, so the number is the speed of a zoom or a simulation while it goes on, and
# afterwards the last one stays. Like the tools, it is a scene of its own over the figure.

struct FrameRate
    scene::Scene
    plate::AbstractPlot
    label::AbstractPlot
    # The times of the pictures in the last second.
    times::Vector{Float64}
    # Whether the window is about to draw its next picture. `Makie.pick` looks at the figure's changes in between.
    is_next::Base.RefValue{Bool}
end

function FrameRate(size)
    scene = Scene(; size, clear = false, camera = Makie.campixel!)
    plate = poly!(scene, rounded(Rect2f(0, 0, 9, 9)); color = (:white, 0.94), strokecolor = RGBf(0.78, 0.8, 0.83), strokewidth = 1)
    label = text!(scene, [Point2f(0)]; text = [""], fontsize = 11, color = INK, align = (:right, :center), font = :regular)
    return FrameRate(scene, plate, label, Float64[], Ref(true))
end

# The scene for the next message about the figure. The number changes only along with something else: otherwise each new number
# would need another picture, which changes the number again.
function scene_over(rate::FrameRate, figure, has_changes)
    (rate.is_next[] && has_changes) || return rate.scene
    rate.is_next[] = false
    now = time()
    push!(filter!(>(now - 1), rate.times), now)
    area = Makie.Rect2i(0, 0, widths(Makie.viewport(figure)[])...)
    Makie.viewport(rate.scene)[] == area || (Makie.viewport(rate.scene)[] = area)
    text = "$(length(rate.times)) FPS"
    rate.label.text[] == [text] || (rate.label.text = [text])
    box = Rect2f(widths(area)[1] - 56, 4, 52, 18)
    change!(rate.plate, rounded(box, 4))
    change!(rate.label, [Point2f(maximum(box)[1] - 7, minimum(box)[2] + 9)])
    return rate.scene
end
scene_over(tools::Tools, figure, has_changes) = tools.scene

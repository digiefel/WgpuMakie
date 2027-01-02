# Draw the frames of a figure without a window, and time them. `measure.jl` takes this file from the version that it measures, because it uses functions that
# are internal to WgpuMakie.
using WgpuMakie
using WgpuMakie: Description, describe!, Desktop

const DEVICE = Desktop.device()

"What draws one figure, with `px` pixels for each unit of its size."
struct Frames
    figure::Any
    px::Int
    description::Description
    picture::Desktop.Picture
    drawing::Desktop.Figure
end
function Frames(figure, px)
    Makie.update_state_before_display!(figure)
    picture = Desktop.Picture(DEVICE, px .* size(Makie.get_scene(figure))...)
    return Frames(figure, px, Description(; msaa = get(ENV, "MSAA", "") == "1"), picture, Desktop.Figure(DEVICE, picture))
end

"Tell the graphics card to draw the figure as it is now."
function draw!(frames::Frames)
    message = copy(describe!(frames.description, frames.figure))
    Desktop.tell!(frames.drawing, message, frames.description.new_arrays)
    Desktop.draw!(frames.drawing, frames.picture, frames.px)
end
"Wait until the graphics card has drawn all frames. Returns the colors of the last one."
colors_of(frames::Frames) = Desktop.pixels(frames.picture)

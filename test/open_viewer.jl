# What tests of large plots need: `viewer.jl` has small ones, and `ten_million.jl` large ones. Both define `DEVICE`, the graphics card.

# A viewer whose core is in this Julia session, so that a test can look into it. The library only runs its commands.
struct OpenViewer
    description::Description
    core::ViewerCore.Viewer
    figure::Desktop.Figure
    picture::Desktop.Picture
    reads_points::Bool
end
# `fewest` is the number of pieces from which on a plot is drawn in parts. Without `reads_points`, each line is drawn with all its points.
function OpenViewer(fig, fewest; reads_points = true, smoothing...)
    picture = Desktop.Picture(DEVICE, size(fig.scene)...)
    viewer = OpenViewer(Description(; smoothing...), ViewerCore.Viewer(), Desktop.Figure(DEVICE, picture), picture, reads_points)
    ViewerCore.set_fewest_pieces!(viewer.core, fewest)
    return viewer
end
function draw!(viewer::OpenViewer, fig)
    (; description, core, figure, picture) = viewer
    Desktop.run!(figure, picture, ViewerCore.read!(core, copy(describe!(description, fig))).words, description.new_arrays)
    viewer.reads_points && foreach(((number, array),) -> ViewerCore.read_points!(core, WgpuMakie.array_bytes(array), Int(number)), description.new_arrays)
    Desktop.run!(figure, picture, ViewerCore.draw!(core, picture.width, picture.height, 1.0f0).words)
    return Desktop.pixels(picture)
end

# How many pieces were drawn of each plot that leaves out some: the visible ones, and those that were missing. For a line, the core knows how many points. For any other plot, the card has
# these numbers in a buffer, so a shader shows each of the ten numbers as the color of a pixel.
function count_drawn(viewer::OpenViewer)
    id, shown = 0x00ffff00, Desktop.Picture(DEVICE, 10, 1)
    list = ViewerCore.Commands()
    ViewerCore.pipeline!(list, id, """
        @group(0) @binding(0) var<storage, read> numbers: array<u32>;
        @vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f { return vec4f(vec2f(vec2u(i & 1, i >> 1)) * 2 - 1, 0, 1); }
        @fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f { return unpack4x8unorm(numbers[u32(at.x)]); }
        """, (ViewerCore.Binding(ViewerCore.READS_BUFFER, ViewerCore.FRAGMENT),); targets = (ViewerCore.Target(ViewerCore.SCREEN_FORMAT, ViewerCore.REPLACE),))
    Desktop.run!(viewer.figure, shown, list.words)
    return map(filter(plot -> plot.exists && plot.selection.count > 0, collect(ViewerCore.core_of(viewer.core).states[1].plots))) do plot
        isempty(plot.chosen) || return Int(plot.chosen[1]), 0
        list = ViewerCore.Commands()
        ViewerCore.group!(list, id, id, plot.selection.draws)
        ViewerCore.render!(list, ViewerCore.Attachment(ViewerCore.SCREEN; clear = (0.0f0, 0.0f0, 0.0f0, 0.0f0)))
        ViewerCore.draw!(list, id, id, 4)
        ViewerCore.finish!(list)
        Desktop.run!(viewer.figure, shown, list.words)
        numbers = reinterpret(UInt32, vec(Desktop.pixels(shown)))
        return Int.((numbers[2], numbers[7]))
    end
end

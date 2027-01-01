# What tests of large plots need: `viewer.jl` has small ones, and `ten_million.jl` large ones. Both define `DEVICE`, the graphics card.

# A viewer whose core is in this Julia session, so that a test can look into it. The library only runs its commands.
struct OpenViewer
    description::Description
    core::ViewerCore.Viewer
    figure::Desktop.Figure
    picture::Desktop.Picture
end
# `fewest` is the number of pieces from which on a plot is drawn in parts.
function OpenViewer(fig, fewest; smoothing...)
    picture = Desktop.Picture(DEVICE, size(fig.scene)...)
    viewer = OpenViewer(Description(; smoothing...), ViewerCore.Viewer(), Desktop.Figure(DEVICE, picture), picture)
    ViewerCore.set_fewest_pieces!(viewer.core, fewest)
    return viewer
end
function draw!(viewer::OpenViewer, fig)
    (; description, core, figure, picture) = viewer
    Desktop.run!(figure, picture, ViewerCore.read!(core, copy(describe!(description, fig))).words, description.new_arrays)
    Desktop.run!(figure, picture, ViewerCore.draw!(core, picture.width, picture.height, 1.0f0).words)
    return Desktop.pixels(picture)
end

# A buffer of each plot that leaves out some pieces, seen through a shader: `color` gives the color of each of `width` pixels from the `numbers`
# in the buffer. The result has one number for each pixel.
function show_buffer(viewer::OpenViewer, buffer_of, width, color)
    id, shown = 0x00ffff00, Desktop.Picture(DEVICE, width, 1)
    list = ViewerCore.Commands()
    ViewerCore.pipeline!(list, id, """
        @group(0) @binding(0) var<storage, read> numbers: array<u32>;
        $color
        @vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f { return vec4f(vec2f(vec2u(i & 1, i >> 1)) * 2 - 1, 0, 1); }
        @fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f { return color(u32(at.x)); }
        """, (ViewerCore.Binding(ViewerCore.READS_BUFFER, ViewerCore.FRAGMENT),); targets = (ViewerCore.Target(ViewerCore.SCREEN_FORMAT, ViewerCore.REPLACE),))
    Desktop.run!(viewer.figure, shown, list.words)
    return map(filter(plot -> plot.exists && plot.selection.count > 0, collect(ViewerCore.core_of(viewer.core).states[1].plots))) do plot
        list = ViewerCore.Commands()
        ViewerCore.group!(list, id, id, buffer_of(plot))
        ViewerCore.render!(list, ViewerCore.Attachment(ViewerCore.SCREEN; clear = (0.0f0, 0.0f0, 0.0f0, 0.0f0)))
        ViewerCore.draw!(list, id, id, 4)
        ViewerCore.finish!(list)
        Desktop.run!(viewer.figure, shown, list.words)
        return collect(reinterpret(UInt32, vec(Desktop.pixels(shown))))
    end
end
# How many pieces the graphics card drew of each plot that leaves out some: the visible ones (sparse/Wave 0 + Wave 1 + overflow), and those that were missing.
function count_drawn(viewer::OpenViewer)
    plots = filter(plot -> plot.exists && plot.selection.count > 0, collect(ViewerCore.core_of(viewer.core).states[1].plots))
    draws = show_buffer(viewer, plot -> plot.selection.draws, ViewerCore.DRAW_WORDS, "fn color(x: u32) -> vec4f { return unpack4x8unorm(select(0u, numbers[x], x < arrayLength(&numbers))); }")
    return map(plots, draws) do plot, numbers
        ViewerCore.is_dense_line(plot) ? Int.((numbers[11] + numbers[16], 0)) :
            plot.way == ViewerCore.WITH_FEWER_POINTS ? Int.((numbers[2], 0)) : Int.((numbers[2], numbers[7]))
    end
end

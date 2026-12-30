# What tests of large plots need: `viewer.jl` has small ones, and `ten_million.jl` large ones. Both define `DEVICE`, the graphics card.

# A viewer whose core is in this Julia session, so that a test can look into it. The library only runs its commands.
struct OpenViewer
    description::Description
    core::ViewerCore.Viewer
    figure::Desktop.Figure
    picture::Desktop.Picture
end
# `fewest` is the number of pieces from which on a plot is drawn in parts. `settings` are those of `Description`, such as `ftbc = true`.
function OpenViewer(fig, fewest; settings...)
    picture = Desktop.Picture(DEVICE, size(fig.scene)...)
    viewer = OpenViewer(Description(; settings...), ViewerCore.Viewer(), Desktop.Figure(DEVICE, picture), picture)
    ViewerCore.set_fewest_pieces!(viewer.core, fewest)
    return viewer
end
function draw!(viewer::OpenViewer, fig)
    (; description, core, figure, picture) = viewer
    Desktop.run!(figure, picture, ViewerCore.read!(core, copy(describe!(description, fig))).words, description.new_arrays)
    Desktop.run!(figure, picture, ViewerCore.draw!(core, picture.width, picture.height, 1.0f0).words)
    return Desktop.pixels(picture)
end

# How many pieces the graphics card drew of each plot that leaves out some: the visible ones, and those that were missing. The card has
# these numbers in a buffer, so a shader shows each number as the color of a pixel.
function count_drawn(viewer::OpenViewer)
    id = 0x00ffff00
    core = ViewerCore.core_of(viewer.core)
    lines = sum(search -> search.lines, core.searches; init = 0)
    shown = Desktop.Picture(DEVICE, max(10, 4lines), 1)
    list = ViewerCore.Commands()
    ViewerCore.pipeline!(list, id, """
        @group(0) @binding(0) var<storage, read> numbers: array<u32>;
        @vertex fn vs(@builtin(vertex_index) i: u32) -> @builtin(position) vec4f { return vec4f(vec2f(vec2u(i & 1, i >> 1)) * 2 - 1, 0, 1); }
        @fragment fn fs(@builtin(position) at: vec4f) -> @location(0) vec4f { return unpack4x8unorm(numbers[u32(at.x)]); }
        """, (ViewerCore.Binding(ViewerCore.READS_BUFFER, ViewerCore.FRAGMENT),); targets = (ViewerCore.Target(ViewerCore.SCREEN_FORMAT, ViewerCore.REPLACE),))
    Desktop.run!(viewer.figure, shown, list.words)
    function read_numbers(buffer)
        list = ViewerCore.Commands()
        ViewerCore.group!(list, id, id, buffer)
        ViewerCore.render!(list, ViewerCore.Attachment(ViewerCore.SCREEN; clear = (0.0f0, 0.0f0, 0.0f0, 0.0f0)))
        ViewerCore.draw!(list, id, id, 4)
        ViewerCore.finish!(list)
        Desktop.run!(viewer.figure, shown, list.words)
        return Int.(reinterpret(UInt32, vec(Desktop.pixels(shown))))
    end
    drawn = Tuple{Int, Int}[]
    for plot in core.states[1].plots
        plot.exists || continue
        if plot.selection.count > 0
            numbers = read_numbers(plot.selection.draws)
            push!(drawn, (numbers[2], numbers[7]))
        elseif plot.line > 0
            search = core.searches[plot.search]
            push!(drawn, (read_numbers(search.draws)[4 * (plot.line - search.before) - 2], 0))
        end
    end
    return drawn
end

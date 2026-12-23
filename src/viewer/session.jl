# # The core in a Julia session

"""
A core of the viewer for a Julia session. `read!` a figure description, and then write a picture of it with `draw!`:

```julia
viewer = Viewer()
read!(viewer, bytes, 1)
draw!(viewer, width, height, px_per_unit)      # returns the commands for the host
```

The core lies outside of the memory that Julia manages. It is given back when Julia finds that nothing uses the `Viewer` any
more, or with `close(viewer)`.
"""
mutable struct Viewer
    core::At{Core}
    # A copy of the last commands, so that they stay valid while the host runs them.
    const commands::Commands
    Viewer() = finalizer(close, new(open_core(), Commands()))
end
function Base.close(viewer::Viewer)
    address(viewer.core) == 0 && return
    close_core!(viewer.core)
    viewer.core = At{Core}(0)
    return
end
core_of(viewer::Viewer) = address(viewer.core) == 0 ? error("The viewer is closed.") : viewer.core

function copy_commands!(viewer::Viewer, list::List{UInt32})
    words = resize!(viewer.commands.words, length(list))
    GC.@preserve words unsafe_copyto!(pointer(words), Ptr{UInt32}(place_of(list, 1)), length(list))
    return viewer.commands
end

"""
Read the messages in `bytes[first:last]`, one after the other. `source` is the number by which the host knows these bytes: the
commands say from where in `source` to fill a buffer. The messages are about the figure `state`, where a new one is the next number.
"""
function read!(viewer::Viewer, bytes::Vector{UInt8}, source::Int, first::Int = 1, last::Int = length(bytes), state::Int = 1)
    checkbounds(bytes, first:last)
    GC.@preserve viewer bytes read!(core_of(viewer), Address(pointer(bytes, first)), last - first + 1, source, state)
    return
end

# These return the commands as `Commands`, which the next call with this viewer writes over.
draw!(viewer::Viewer, width::Int, height::Int, px::Float32, state::Int = 1) =
    GC.@preserve viewer copy_commands!(viewer, draw!(core_of(viewer), width, height, px, state))
draw_between!(viewer::Viewer, first::Int, second::Int, moment::Float32, width::Int, height::Int, px::Float32) =
    GC.@preserve viewer copy_commands!(viewer, draw_between!(core_of(viewer), first, second, moment, width, height, px))
draw_numbers!(viewer::Viewer, width::Int, height::Int, px::Float32, area::Rectangle, state::Int = 1) =
    GC.@preserve viewer copy_commands!(viewer, draw_numbers!(core_of(viewer), width, height, px, area, state))

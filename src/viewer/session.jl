# # The core in a Julia session

"""
A core of the viewer for a Julia session. `read!` a figure description, and then write a frame of it with `draw!`:

```julia
viewer = Viewer()
read!(viewer, bytes)                           # returns the commands that fill buffers from the arrays of the figure
draw!(viewer, width, height, px_per_unit)      # returns the commands that draw it
```

The core lies outside of the memory that Julia manages. It is given back when Julia finds that nothing uses the `Viewer` any
more, or with `close(viewer)`.
"""
mutable struct Viewer
    core::At{Core}
    # A copy of the last commands, so that they stay valid while the host runs them.
    const commands::Commands
    Viewer(largest_buffer = EVERY_CARD_ALLOWS, mixes_values = false) = finalizer(close, new(open_core(largest_buffer, mixes_values), Commands()))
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
    read!(viewer, bytes, state = 1, first = 1, last = length(bytes)) -> commands

Read the messages in `bytes[first:last]`, one after the other. They are about the figure `state`, where a new one is the next
number. The commands fill buffers from the arrays that belong to these messages.
"""
function read!(viewer::Viewer, bytes::Vector{UInt8}, state::Int = 1, first::Int = 1, last::Int = length(bytes))
    checkbounds(bytes, first:last)
    return GC.@preserve viewer bytes copy_commands!(viewer, read!(core_of(viewer), Address(pointer(bytes, first)), last - first + 1, state))
end

# Show the core all points of the array `number` of a figure, if it needs them for a line: see `choose_copies!`.
function read_points!(viewer::Viewer, bytes::Vector{UInt8}, number::Int, state::Int = 1)
    GC.@preserve viewer bytes begin
        width = wants_points(core_of(viewer), state, number)
        width == 0 && return nothing
        for from in 0:(width * POINTS_AT_ONCE):(length(bytes) - 1)
            read_points!(core_of(viewer), state, number, Address(pointer(bytes, from + 1)), from ÷ width, min(POINTS_AT_ONCE, (length(bytes) - from) ÷ width))
        end
    end
    return nothing
end

# These return the commands as `Commands`, and so does `read!`. The next call with this viewer writes over them.
draw!(viewer::Viewer, width::Int, height::Int, px::Float32, state::Int = 1) =
    GC.@preserve viewer copy_commands!(viewer, draw!(core_of(viewer), width, height, px, state))
draw_between!(viewer::Viewer, first::Int, second::Int, moment::Float32, width::Int, height::Int, px::Float32) =
    GC.@preserve viewer copy_commands!(viewer, draw_between!(core_of(viewer), first, second, moment, width, height, px))
draw_saved!(viewer::Viewer, now::Float64, first::Int, second::Int, moment::Float32, width::Int, height::Int) =
    GC.@preserve viewer copy_commands!(viewer, draw_saved!(core_of(viewer), now, first, second, moment, width, height))
draw_now!(viewer::Viewer, now::Float64, width::Int, height::Int, px::Float32) =
    GC.@preserve viewer copy_commands!(viewer, draw_now!(core_of(viewer), now, width, height, px))
is_moving(viewer::Viewer) = GC.@preserve viewer is_moving(core_of(viewer))
is_playing(viewer::Viewer) = GC.@preserve viewer is_playing(core_of(viewer))
set_fewest_pieces!(viewer::Viewer, pieces::Int) = GC.@preserve viewer set_fewest_pieces!(core_of(viewer), pieces)
drop_frame!(viewer::Viewer, out_of_sight::Bool) = GC.@preserve viewer copy_commands!(viewer, drop_frame!(core_of(viewer), out_of_sight))
draw_numbers!(viewer::Viewer, width::Int, height::Int, px::Float32, area::Rectangle, state::Int = 1) =
    GC.@preserve viewer copy_commands!(viewer, draw_numbers!(core_of(viewer), width, height, px, area, state))

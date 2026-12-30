"""
The host of the viewer on the desktop. It runs the commands of the viewer core with wgpu, opens windows with GLFW, and draws in them or into
pictures.

Like the core, it manages its own memory and needs nothing of a running Julia. `gen/core/build.jl` compiles both to one library, and
WgpuMakie calls that: see `Desktop`. This module exists only while Julia builds the library.
"""
module ViewerHost

using ..Main: link_calls, @exported, ViewerCore
include(link_calls, "C.jl")
using .C
using ..ViewerCore: Record, At, Address, Region, Items, List, Index, address, load, store!, after, take, let_go, fault, as, piece!, new!,
    new_list!, set_length!, place_of, copy_bytes!, find, put!, drop!, let_go!, mixed, next!, text!, @t_str, Letters, Words, Core, open_core, close_core!, read!, draw_between!, draw_now!, is_moving, drop_frame!, draw_numbers!, find_limits!
import ..ViewerCore: given!, give_back!
for file in ("system.jl", "device.jl", "surface.jl", "host.jl", "figure.jl", "glfw.jl", "app.jl", "window.jl", "wayland.jl", "thread.jl", "library.jl")
    include(link_calls, file)
end

end

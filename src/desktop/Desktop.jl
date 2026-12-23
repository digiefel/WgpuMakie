"""
The host of the viewer in a Julia process. It runs the commands of the viewer core with wgpu, whose C library
comes with `wgpu_native_jll`, and draws in a window of GLFW or into a picture.
"""
module Desktop

include("C.jl")
using .C
using Libdl: Libdl
using GLFW: GLFW
using GLFW.GLFW_jll: libglfw
using wgpu_native_jll: libwgpu_native
import ..ViewerCore

include("device.jl")
include("surface.jl")
include("host.jl")
include("window.jl")
include("scrolling.jl")

end

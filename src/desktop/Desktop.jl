"""
The viewer on the desktop: it draws figures with the graphics card, in windows and into pictures.

The work happens in a library, which `gen/core/build.jl` compiles from `ViewerCore` and `ViewerHost`. It draws with the library of wgpu, and has
a thread of its own for the windows, which Julia never stops. This module calls the library:

    ┌───────────────────────────┐  messages about the figure   ┌──────────────────────────────┐
    │ Julia: Makie, `describe!` │ ───────────────────────────▶ │ library: core, host, windows │ ──▶ graphics card
    │                           │ ◀─────────────────────────── │                              │ ◀── user
    └───────────────────────────┘  what the user did           └──────────────────────────────┘
"""
module Desktop

using Libdl: Libdl
using wgpu_native_jll: wgpu_native_jll
import ..desktop_viewer_path

include("library.jl")
include("glfw.jl")
include("refresh.jl")
include("window.jl")
include("scrolling.jl")
include("composing.jl")

end

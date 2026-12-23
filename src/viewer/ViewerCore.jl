"""
The core of the viewer: plain Julia that decides what to draw, and that compiles to WebAssembly.

The core never touches the graphics card. It writes [`Commands`](@ref), and the *host*, the program between
the core and the graphics card, runs them: `Desktop` in a Julia process, and a small JavaScript file in a web
page.

    ┌────────────────┐  Commands, as bytes   ┌──────────────────────────┐
    │ ViewerCore     │ ────────────────────▶ │ host                     │ ──▶ graphics card
    │ what to draw   │ ◀──────────────────── │ Desktop, or a JavaScript │
    └────────────────┘  a pipeline is ready  │ file in a web page       │
                                             └──────────────────────────┘

The code here makes no dynamic calls, because the compiler to WebAssembly refuses them.
"""
module ViewerCore

include("commands.jl")
include("shaders.jl")
include("kinds.jl")
include("reader.jl")
include("figure.jl")
include("frame.jl")
include("between.jl")

end

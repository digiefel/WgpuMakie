"""
The core of the viewer: plain Julia that decides what to draw, and that compiles to WebAssembly.

The core never touches the graphics card. It writes [`Commands`](@ref), and the *host*, the program between
the core and the graphics card, runs them: `ViewerHost` on the desktop, and a small JavaScript file in a browser.

    ┌────────────────┐  Commands, as bytes   ┌─────────────────────────────┐
    │ ViewerCore     │ ────────────────────▶ │ host                        │ ──▶ graphics card
    │ what to draw   │ ◀──────────────────── │ ViewerHost, or a JavaScript │
    └────────────────┘  a pipeline is ready  │ file in a browser           │
                                             └─────────────────────────────┘

The core manages its own memory (`memory.jl`), so it needs neither Julia's garbage collector nor anything else of a running
Julia. `gen/core/build.jl` compiles it for the two places where it runs:

- the library for the desktop, together with the host and wgpu
- the browser, as WebAssembly

`library.jl` has the functions by which a program or JavaScript in a browser uses the core. In the tests, the same code also runs in a Julia session, as a
[`Viewer`](@ref).
"""
module ViewerCore

include("memory.jl")
include("constants.jl")
include("commands.jl")
include("shaders.jl")
include("kinds.jl")
include("reader.jl")
include("figure.jl")
include("paint.jl")
include("animate.jl")
include("frame.jl")
include("order.jl")
include("large.jl")
include("between.jl")
include("play.jl")
include("limits.jl")
include("move.jl")
include("gestures.jl")
include("session.jl")
include("library.jl")
include("parts.jl")

end

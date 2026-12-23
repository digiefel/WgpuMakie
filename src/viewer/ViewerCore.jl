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

The core manages its own memory (`memory.jl`), so it needs neither Julia's garbage collector nor anything else of a running
Julia. The same code runs in three places:

- in a Julia session, as a [`Viewer`](@ref)
- in a library for programs without Julia, together with `Desktop` and wgpu
- in a web page, as WebAssembly

`gen/core/build.jl` compiles the last two. `library.jl` has the functions by which a program or a page uses the core.
"""
module ViewerCore

include("memory.jl")
include("constants.jl")
include("commands.jl")
include("shaders.jl")
include("kinds.jl")
include("reader.jl")
include("figure.jl")
include("frame.jl")
include("large.jl")
include("between.jl")
include("session.jl")
include("library.jl")

end

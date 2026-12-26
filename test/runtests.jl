using Test
using WgpuMakie
using Colors
using GeometryBasics
using Grafico

@test Makie.current_backend() === WgpuMakie

# The tests in `figures.jl` are the same for both viewers.
function test_figures(viewer)
    global VIEWER = viewer
    return include("figures.jl")
end

# The test argument "desktop" runs only the tests of the Julia viewer, which need no Rust.
include("desktop.jl")
include("viewer.jl")
include("memory.jl")
include("camera.jl")
include("julia_screen.jl")
include("animations.jl")
include("transitions.jl")
include("shaders.jl")
Sys.isapple() && include("mac_input.jl")
test_figures(:julia)
"desktop" in ARGS && exit()

test_figures(:rust)
include("rust_viewer.jl")

# The WebAssembly viewer in a web page: its size and how fast a page shows a figure. The test
# argument "native" leaves it out, for a computer without the web viewer's build, such as CI.
"native" in ARGS || include("web.jl")

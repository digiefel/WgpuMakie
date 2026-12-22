# A web viewer for WgpuMakie, written in Julia (experiment)

`viewer3.jl` reads the messages that WgpuMakie sends for two figures and says what to draw at any moment between them. WasmCodegen.jl compiles it to WebAssembly (`server.jl`). `gpu3.js` holds the shaders and the calls to WebGPU. `plotfig.jl` makes the two figures. `build_page.py` puts everything into `page.html`.

`safari/shots.swift` opens the built page (`safari/axes.html`) in Safari's engine on a Mac, without a window, and saves its pictures: `swift safari/shots.swift safari/axes.html`.

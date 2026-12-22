# A web viewer for WgpuMakie, written in Julia (experiment)

`viewer3.jl` reads the messages that WgpuMakie sends for two figures and says what to draw at any moment between them. WasmCodegen.jl compiles it to WebAssembly (`server.jl`). `gpu3.js` holds the shaders and the calls to WebGPU. `plotfig.jl` makes the two figures.

`safari/shots.swift` opens the built page (`safari/fixed.html`) in Safari's engine on a Mac, without a window, and saves its pictures: `swift safari/shots.swift safari/fixed.html`.

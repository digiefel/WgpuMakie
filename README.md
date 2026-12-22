# A web viewer for WgpuMakie, written in Julia (experiment)

`viewer4.jl` reads the messages that WgpuMakie sends for two figures and says what to draw at any moment between them. WasmCodegen.jl compiles it to WebAssembly (`server.jl`). `gpu3.js` holds the shaders and the calls to WebGPU. `plotfig.jl` and `textfig.jl` make the figures. `film.js` draws some moments in Chromium, and `native.jl` runs the Julia code without a browser.

A text that changes either melts, so that its letters soften into drops where they stand and harden as the new letters, or it is written as in Manim: the outline is drawn and then filled. Ticks shrink into the axis and grow out of it.

 `build_page.py` puts everything into `page.html`.

`safari/shots.swift` opens the built page (`safari/axes.html`) in Safari's engine on a Mac, without a window, and saves its pictures: `swift safari/shots.swift safari/axes.html`.

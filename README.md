# WgpuMakie.jl

`WgpuMakie` is a Makie backend that draws figures with `wgpu`, in a window on screen, into image
files, or in a web page with WebGPU. It draws 2D and 3D plots, and it has an editor for the plot
and its layout, which stays open beside the figure.

```julia
using WgpuMakie
WgpuMakie.activate!()

fig = scatter(1:10, rand(10))
display(fig)              # opens a window
save("points.png", fig)
save("points.svg", fig)   # vector shapes, one group for each plot
```

As in GLMakie, `display` shows each new figure in the window that is already open, which draws it
at once. `display(WgpuMakie.Screen(), fig)` opens a window of its own for `fig`.

The viewer, the Rust program that draws the figure, comes prebuilt: Pkg installs it with
WgpuMakie, for macOS on Apple silicon and for Linux on x86-64. To work on the Rust code, build the
viewer and tell WgpuMakie to use your build, which takes effect when Julia starts again:

```bash
cd crates && cargo build --release --bin wgpu-makie-viewer
julia --project=. -e 'using WgpuMakie; WgpuMakie.use_local_build!()'
```

To publish new viewers, raise the version in `Project.toml` and push it to `main`. The workflow
`.github/workflows/build.yml` then builds the viewers, commits the `Artifacts.toml` that names them,
tags that commit with the version and publishes the release.

[`examples/`](examples/README.md) shows one feature in each script, from 2D lines to 10 million
points, live streaming at 60 Hz, annotations and the editor.

## How it runs

Julia keeps the figure, and the viewer draws it. The viewer runs as a process of its own,
`wgpu-makie-viewer`, and Julia talks to it through a Unix socket. Each message starts with its
length in 4 bytes, little-endian, and holds MessagePack with the arrays of the plots as raw binary.

```text
┌──────────────────────────┐   Unix socket: MessagePack   ┌──────────────────────────────┐
│ Julia                    │ ───────────────────────────► │ wgpu-makie-viewer            │
│ the figure, Observables, │   plots, camera, changes     │ window, GPU drawing, picking │
│ the REPL                 │ ◄─────────────────────────── │ editor                       │
└──────────────────────────┘   clicks, edits, images      └──────────────────────────────┘
```

Running apart keeps the window responsive: on macOS the window's events need the main thread of
their process, and a long Julia computation or a garbage collection pause in Julia never drops a
frame. The REPL also stays free. The same messages reach a viewer in a desktop client or a web page.

## The Rust crates

The viewer is a set of crates in [`crates/`](crates/):

| Crate | What it does |
|---|---|
| `wgpu-makie-proto` | the messages: Makie's plot types, scenes, cameras and editor state; no GPU or system code |
| `wgpu-makie-scene` | the scene of a figure: cameras, axis ticks, hit testing, linked axes, simplified lines for very many points |
| `wgpu-makie-render` | drawing with `wgpu`: lines, markers, meshes, surfaces, volumes, and a picking pass that tells which plot is under the pointer |
| `wgpu-makie-editor` | the editor's panels and tools, drawn with `egui` |
| `wgpu-makie-svg` | the SVG writer that `save("x.svg", fig)` uses |
| `wgpu-makie-native` | the program `wgpu-makie-viewer`, with a window or, for `save`, without one |
| `wgpu-makie-embed` | the viewer without a window of its own, for an application that gives it one |
| `wgpu-makie-web` | the viewer compiled to WebAssembly, which draws with WebGPU in a page |

Pkg installs the web viewer too. `WgpuMakie.web_viewer_folder()` gives its folder, which holds
`viewer.js`, `pixels.js` and the WebAssembly module; a web page imports `openViewer` from
`viewer.js`. To build it yourself, for `use_local_build!`, run [`web/build.sh`](web/build.sh). It
needs the `wasm32-unknown-unknown` Rust target and `wasm-bindgen-cli` at the version in
`crates/Cargo.lock`.

## Tests

`julia --project=. -e 'using Pkg; Pkg.test()'` runs the tests from this folder. They include
`test/web.jl`, which runs on macOS only: it opens a figure of the web viewer in Chrome for Testing,
and checks the size of the viewer and how fast the page shows the figure against target limits.
You can also run it alone with
`julia --project=. test/web.jl`.

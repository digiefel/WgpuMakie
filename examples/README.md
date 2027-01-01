# WgpuMakie Examples

Each script opens an interactive viewer window showing one `WgpuMakie` feature.

## Examples

- `01_lines_scatter_2d.jl`: A basic 2D figure: lines, segments, colored scatter points, and axis labels.
- `02_3d_surface_mesh.jl`: A basic 3D figure: shaded surface, mesh, and instanced `meshscatter!`.
- `03_grafico_editor_resize.jl`: Resize the window freely while a hyper-complex Grafico plot follows; run on `WgpuMakie` (default) or `GLMakie` (`gl` argument) to compare. The plot editor panel is WgpuMakie-only.
- `04_large_scale_10m.jl`: The README large-scale figure: 10,000,000 points with single-sample spikes, and two zooms whose y axes auto-scale via `Makie.data_limits`.
- `05_live_streaming_60hz.jl`: Live 2-channel `Observable` waveform and peak marker updated at 60 Hz.
- `06_transition_wavefront.jl`: The README transition figure: a golden wavefront glides noisy points into a sine curve with a custom `Transition` shader.
- `07_hero_morph.jl`: The README hero figure: 80,000 points morph on the GPU from a 3D torus knot into a 2D phase projection while the title writes itself in.
- `08_transparency_3d.jl`: The README 3D transparency figure: a trefoil knot inside a toroidal glass shell and three interleaved Borromean rings, depth-sorted on the GPU.
- `09_fluid.jl`: A fluid that carries a million particles, computed on the graphics card by functions written in Julia.
- `10_blob.jl`: A scatter plot of a million points that turns into a ball of thick fluid, which holds together without gravity and moves by itself.

## Running

Run any example from the repository root with `--project=examples`, the environment that provides both `WgpuMakie` and `Grafico`. Scripts wait for the viewer window to close when launched with `julia`, and return to the REPL when launched with `julia -i`:

```bash
julia --project=examples examples/01_lines_scatter_2d.jl
julia -i --project=examples examples/01_lines_scatter_2d.jl
```

The Grafico editor resize example can also run on GLMakie, which must be installed in the examples environment:

```bash
julia --project=examples examples/03_grafico_editor_resize.jl gl
```

## The viewer in webpages

Build the viewer for browsers. JavaScript draws a figure with `openViewer` of
`web/window.js`, from the messages that a `WgpuMakie.Screen(send)` gives to its function `send`:

```bash
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl web
```

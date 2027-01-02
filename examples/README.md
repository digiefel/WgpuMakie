# WgpuMakie Examples

Each script shows one `WgpuMakie` feature in an interactive viewer window, except the last one, which saves a video.

## Examples

- `01_primitives.jl`: The eleven plot functions that WgpuMakie draws itself, one in each panel, from `lines!` to `voxels!`.
- `02_resize_complex_layout.jl`: A figure with 50 axes in nested grids, colorbars and linked limits. Resize the window to see how quickly it follows.
- `03_large_scale_10m.jl`: The README large-scale figure: 10,000,000 points with single-sample spikes, and two zooms whose y axes auto-scale via `WgpuMakie.data_limits`.
- `04_live_streaming_60hz.jl`: Live 2-channel `Observable` waveform and peak marker updated at 60 Hz.
- `05_transition_wavefront.jl`: The README transition figure: a golden wavefront glides noisy points into a sine curve with a custom `Transition` shader.
- `06_temperature_transition.jl`: Compare two temperature maps with a GPU-interpolated heatmap and a fixed color scale.
- `07_transparency_3d.jl`: The README 3D transparency figure: a trefoil knot inside a toroidal glass shell and three interleaved Borromean rings, depth-sorted on the GPU.
- `08_fluid.jl`: A fluid that carries a million particles, computed on the graphics card by functions written in Julia.
- `09_blob.jl`: A scatter plot of a million points that turns into a ball of thick fluid, which holds together without gravity and moves by itself.
- `10_trefoil.jl`: The animation at the top of the README, with slightly different timing of the captions. `play!` moves the samples and the captions, Julia computes 144,000 more markers for each frame, and `record` saves all of it as `trefoil.mp4`.

## Running

Run any example from the repository root with `--project=examples`, the environment that provides their packages. Scripts wait for the viewer window to close when launched with `julia`, and return to the REPL when launched with `julia -i`:

```bash
julia --project=examples examples/01_primitives.jl
julia -i --project=examples examples/01_primitives.jl
```

## The viewer in webpages

Build the viewer for browsers. JavaScript draws a figure with `openViewer` of
`web/window.js`, from the messages that a `WgpuMakie.Screen(send)` gives to its function `send`:

```bash
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl web
```

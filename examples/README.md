# WgpuMakie Examples

Each script opens an interactive viewer window showing one `WgpuMakie` or `Grafico` feature.

## Examples

- `01_lines_scatter_2d.jl`: 2D lines, segments, colored scatter points, and axis labels.
- `02_3d_surface_mesh.jl`: 3D shaded surface, mesh, and instanced `meshscatter!`.
- `03_heatmap_image.jl`: Colormapped `heatmap!` with a colorbar and RGBA `image!`.
- `04_grafico_quickstart.jl`: Grammar-of-graphics `Grafico.@plot` rendered by `WgpuMakie`.
- `05_live_editor.jl`: The live editor of a Grafico plot, which shows the code of the edited plot.
- `06_10m_points_lod.jl`: 10,000,000-point curve drawn as a simplified line that keeps its spikes.
- `07_live_streaming_60hz.jl`: Live 2-channel `Observable` waveform and peak marker updated at 60 Hz.
- `08_linked_axes_and_3d_compose.jl`: Multi-panel figure with linked linear and `log10` 2D axes, a colorbar, and a 3D `Axis3` scene.
- `09_annotations_and_fit_labels.jl`: The result of a fit, a callout, an arrow, a span, a line and texts in a plot, which the editor changes like the rest of the plot.
- `10_interactive_layout_insets_brush.jl`: Two plots with a zoom inset, a legend and a colorbar, and a function that runs when the user selects points.
- `11_fluid.jl`: A fluid that carries a million particles, computed on the graphics card by functions written in Julia.
- `12_blob.jl`: A scatter plot of a million points that turns into a ball of thick fluid, which holds together without gravity and moves by itself.

## Running

Run any example from the repository root with `--project=examples`, the environment that provides both `WgpuMakie` and `Grafico`. Scripts wait for the viewer window to close when launched with `julia`, and return to the REPL when launched with `julia -i`:

```bash
julia --project=examples examples/01_lines_scatter_2d.jl
julia -i --project=examples examples/01_lines_scatter_2d.jl
```

## The viewer in webpages

Build the viewer for browsers. JavaScript draws a figure with `openViewer` of
`web/window.js`, from the messages that a `WgpuMakie.Screen(send)` gives to its function `send`:

```bash
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl web
```

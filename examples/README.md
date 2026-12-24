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

## The editor of the viewer in Rust

This editor is a panel of the window, with `WgpuMakie.activate!(viewer = :rust)`. While it is open, drag any of these to change the layout of the figure:

- **A plot**: drag it by the tab on its top edge. While the pointer is over a plot, the editor outlines its box, so the tab shows where the plot is even when its spines are hidden. With the `Edit` tool, you can also drag it by any point inside it. Drop it near a side of another plot to put it on that side, or in the middle to swap the two plots.
- **A legend, colorbar or label**: drop it beside a plot, or beside another legend, colorbar or label. To place it along several plots, drop it just outside them, near the gap between two plots. You can also drop a legend inside any plot.
- **An inset**: drag it to move it, or drag one of its corners to resize it. You can drop it in any plot.
- **The divider between two rows or columns of plots**: drag it to resize them.

Near an edge of the figure, a drop places a plot, legend, colorbar or label along that whole edge. During a drag, the viewer shows where everything will land, and undo brings back the layout from before the drop.

In a plot made with `@plot`, you can drag the legend, the colorbars and the insets, and each change also changes the code of the plot. If the plot has no colorbar, you can drag its dividers too. A legend or an inset inside a plot always goes in the first one.

To add an annotation, select one from the menu, such as `Text` or `Arrow`, and click or drag in a plot. You can then drag its handles. The `Annotations & Layout` tab shows the line of code that draws each annotation, where you can also edit, hide or remove it. In a plot made with `@plot`, this is a line of the plot. In any other figure, it is a Makie line such as `text!(ax, 3.1, 0.5; text = "Note")`, where `ax` is the axis, and you can copy it into your script. Only a plot made with `@plot` can get a new zoom inset.

Select `Brush` to select the points in a rectangle.

## Running

Run any example from the repository root with `--project=examples`, the environment that provides both `WgpuMakie` and `Grafico`. Scripts wait for the viewer window to close when launched with `julia`, and return to the REPL when launched with `julia -i`:

```bash
julia --project=examples examples/01_lines_scatter_2d.jl
julia -i --project=examples examples/01_lines_scatter_2d.jl
```

## WebAssembly Viewer

Build the viewer for web pages. A page draws a figure with `openViewer` of
`web/page.js`, from the messages of `WgpuMakie.display_in_client`:

```bash
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl web
```

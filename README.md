# WgpuMakie.jl

`WgpuMakie` is a rendering backend for [Makie](https://makie.org/), Julia's plotting library. It draws Makie figures with `wgpu` on the graphics card: in native desktop windows, into PNG/JPEG image files, or in webpages with WebGPU.

If you are coming from the [website](https://digiefel.github.io/WgpuMakie/), every figure there is authored in Julia with Makie and drawn by the same WgpuMakie renderer compiled to WebAssembly.

- **2D and 3D plots at scale:** GPU-side culling and thinning keep up to millions of points responsive on desktop and in the browser without dropping single-sample spikes.
- **Interactive desktop windows:** Built-in corner toolbar for zooming, selecting points, and reading hover tooltips, plus optional live editing and annotations with [Grafico](https://github.com/digiefel/Grafico).
- **Web output in three modes:** One self-contained HTML file with no server or Julia needed, scriptable figures for your own webpage (~94 kB gzipped renderer), or live figures driven by a running Julia process.
- **GPU transitions and animations:** Smoothly morph between figure states with built-in transitions, or write custom element and pixel shaders in Julia with `WebGPU.jl`.

## Install

WgpuMakie requires Julia 1.12 or later. Install it from GitHub with Julia's package manager:

```julia
using Pkg
Pkg.add(url = "https://github.com/digiefel/WgpuMakie")
```

The *viewer* (the compiled library that draws figures) comes prebuilt and is installed automatically for:

- macOS on Apple silicon
- Linux on x86-64
- Windows on x86-64

Web figures need a modern browser with WebGPU and hardware acceleration enabled.

## Quick start

In Makie, you build a `Figure` containing blocks such as a 2D `Axis` or a 3D `LScene`, and add plot layers to them with mutating functions like `lines!` and `scatter!`. Loading `WgpuMakie` activates it as the current Makie backend automatically:

```julia
using WgpuMakie

x = range(0, 2π; length = 200)
fig = Figure()
ax = Axis(fig[1, 1]; xlabel = "x", ylabel = "y", title = "Signal")
lines!(ax, x, sin.(x); linewidth = 2, label = "sin(x)")
scatter!(ax, x[1:10:end], sin.(x[1:10:end]); markersize = 10, label = "samples")
axislegend(ax)

display(fig)                               # opens an interactive window
save("signal.png", fig)                    # saves an image (PNG or JPEG)
save("signal.html", fig; title = "Signal") # saves a self-contained webpage
```

A few basics about windows, options, and output:

- **Switching and configuring:** If another Makie backend is loaded, call `WgpuMakie.activate!()` to switch back. Both `activate!` and `display` accept screen options: `title`, `size`, `visible`, `px_per_unit`, `scroll` (`:zoom` or `:pan`), `toolbar` (`true` by default), `fps`, and `folder` (for web output).
- **One window or many:** As in GLMakie, `display(fig)` reuses the window that is already open. Call `display(WgpuMakie.Screen(), fig)` to open a separate window for `fig`.
- **Supported file formats:** `save` writes PNG, JPEG, and interactive HTML webpages (not SVG or PDF).
- **Examples:** [`examples/`](examples/README.md) has one runnable script per feature, from 2D lines and 3D surfaces to 10 million points, 60 Hz streaming, annotations, and GPU particle simulations.

## Interactive windows and live editing

Move the pointer over any WgpuMakie window to show a small toolbar in the corner. It works with a mouse or touch and needs no extra packages:

- **Zoom / pan** (default): Drag to zoom to a rectangle, right-drag to move, scroll to zoom (or pan when `scroll = :pan`), and hold `x` or `y` to restrict zoom or pan to one axis.
- **Select points:** Drag a rectangle to highlight points in an axis and see a summary note with the count and x/y ranges.
- **Tooltips:** Toggle hover inspection to read the values of the point under the pointer (respects Makie's `inspector_label` attribute).

Set `toolbar = false` in `activate!` or `display` to hide the bar.

With [Grafico](https://github.com/digiefel/Grafico) loaded, desktop windows gain live editing features:

- A **+** button in the toolbar adds text, arrows, spans, and other annotations to the figure.
- A **plot editor** button opens `Grafico.plot_editor(fig)` in a window of its own, where you can change layers, scales, theme, and legend, undo with Ctrl+Z, and copy the updated Julia code.
- Legends, colorbars, insets, and plots can be dragged directly in the figure.

Each figure built from a Grafico plot has an editor ready. For a plain Makie figure, call `Grafico.editor(fig)` first. Edits are recorded as steps on a timeline, as in an animation: `Grafico.seek!(Grafico.timeline(fig), 0)` shows the figure before the first edit.

<img src="docs/pictures/style.png" alt="A Grafico plot beside the editor window showing theme buttons and an open color picker" width="700">

## Large datasets

WgpuMakie moves culling and thinning onto the graphics card so large plots stay responsive as you zoom and pan, both in desktop windows and on the web:

- Dense 2D lines are simplified on the GPU while keeping single-sample spikes visible (see [`examples/06_10m_points_lod.jl`](examples/06_10m_points_lod.jl)).
- Dense scatter plots skip hidden markers and redundant overlapping markers in the same sub-pixel slot.
- Transparent 3D plots are ordered by depth on the GPU so closer pieces correctly blend in front of farther ones.

`Makie.data_limits(plot, left..right)` computes the bounding box of the part of `plot` between two `x` values. On desktop, for large plots (and GPU-animated plots), the graphics card computes that box directly from the buffers it already holds. Paired with `ax.finallimits` (a reactive `Observable` in Makie that fires whenever the axis view changes), the y axis can follow the data in view as you zoom along x:

```julia
xlimits = map(box -> (minimum(box)[1], maximum(box)[1]), ax.finallimits; ignore_equal_values = true)
on(xlimits) do (left, right)
    box = Makie.data_limits(plot, left..right)
    isfinite(widths(box)[2]) && ylims!(ax, minimum(box)[2], maximum(box)[2])
end
```

<img src="docs/pictures/data-limits.png" alt="A line of a million points, a part of 40,000 and a part of 1,000. In each, the y axis has the limits of the points in view" width="800">

## Transitions and GPU animations

`play!` turns a figure into its next version over a duration, running the motion on the graphics card so it stays smooth even while Julia is busy. WgpuMakie includes ready-made transitions under `Shaders` (no extra packages needed):

- `Shaders.Fade`: cross-fades plots that appear, disappear, or cannot be mixed.
- `Shaders.Shrink`: shrinks lines, markers, and text.
- `Shaders.Melt`: melts one text into another (or writes it when no previous text exists).
- `Shaders.Write`: draws the outline of text like a pen, then fills it.

With `WebGPU.jl` loaded, you can also write custom `Transition` functions in Julia that run on the GPU for every element (`elements`) or every pixel (`pixels`):

```julia
using WgpuMakie, WebGPU
using WgpuMakie: Shader, Shaders, Transition, play!

# Each marker flies on an arc, and is red on the way.
function bend(before, after, moment, i)
    straight = (1 - moment) * before.positions[i] + moment * after.positions[i]
    return (; positions = straight + Vec3f(0, 0.4f0 * sinpi(moment), 0))
end
function flash(now, moment, i)
    red = sinpi(moment)
    return Vec4f(now.color[1] + red, (1 - red) * now.color[2], (1 - red) * now.color[3], now.color[4])
end

x = range(0, 10; length = 40)
fig = Figure()
ax = Axis(fig[1, 1]; title = "Measured", limits = (-0.5, 10.5, -1.6, 2.3))
points = scatter!(ax, x, sin.(x) .+ 0.3 .* randn(40); markersize = 14, color = :royalblue)
display(fig)

shader = Shader(
    Makie.Text => Shaders.Write,
    points => Transition(elements = bend, pixels = flash),
)
play!(fig, shader; duration = 1) do
    points[2] = sin.(x)
    ax.title = "Fitted"
end
```

<img src="docs/pictures/shader.png" alt="The moments 0.2, 0.5 and 0.8: markers with noise, then higher and bright red, then near a sine curve, while a pen writes the title Fitted over Measured" width="800">

Replacing `Transition` with `Animation` runs a continuous simulation on the GPU—Julia steps out of the loop until you call `close(animation)`. Animations support persistent GPU `state` arrays, initialization passes (`start`), live `Observable` `parameters`, and atomic scatter-add passes with `Each` and `Add`. See [`examples/11_fluid.jl`](examples/11_fluid.jl) (a million-particle wind tunnel) and [`examples/12_blob.jl`](examples/12_blob.jl) (a million-particle 3D living blob).

The docstrings of `WgpuMakie.Shader`, `WgpuMakie.Shaders`, `WgpuMakie.Transition`, and `WgpuMakie.Animation` document every argument and GPU constraint (such as using 32-bit floats like `0.5f0`).

## Figures on the web

There are three ways to put a WgpuMakie figure in a browser, depending on whether you want a standalone file, custom webpage control, or full Julia interactivity.

### Self-contained HTML file

`save` writes a single `.html` file that needs neither Julia nor a web server:

```julia
save("points.html", fig; title = "Ten points")
```

The file bundles the figure data, the viewer, and a PNG fallback. The viewer fills the window sharply at any size.

Without Julia running, the reader can:

- Rotate, pan, and zoom 3D `LScene` views with a mouse or touch.
- Pan and zoom flat scenes that use `cam2d!`: left-drag zooms to a rectangle (like a Makie `Axis`), right-drag pans, a finger pans (or zooms to a rectangle after a short hold), and double-clicking resets the view.
- Watch GPU `Animation`s running continuously on the graphics card.

An `Axis` or `Axis3` stays at its saved view, because only Makie in Julia can recompute its ticks and layout after a zoom or rotation.

To embed the file in another webpage, serve both from the same website and match the frame's aspect ratio to the figure:

```html
<iframe src="points.html" title="Ten points" style="width: 100%; aspect-ratio: 600 / 450; border: 0" loading="lazy"></iframe>
```

WebGPU works on local files and `https` websites. Where WebGPU is unavailable, the webpage displays the embedded PNG (its resolution is controlled by `px_per_unit`).

### Scriptable figures in your own webpage

Save figures with a `folder` when your webpage loads and controls them directly—for example, to morph from one figure to another as the reader scrolls:

```julia
save("sky.html", sky; folder = "figures")
save("diagram.html", diagram; folder = "figures")
```

`save` writes `viewer.js` and the large arrays into `figures/`. Figures with identical arrays share the same files on disk and the same memory on the graphics card. Each `.html` file still opens on its own, though it now needs a web server because browsers block local file fetches.

Your webpage can draw both figures onto a single canvas:

```html
<canvas id="canvas" width="1200" height="900"></canvas>
<script type="module">
import { open } from './figures/viewer.js'

const viewer = await open(document.getElementById('canvas'))
const sky = await viewer.load('sky.html'), diagram = await viewer.load('diagram.html')

await viewer.compile(sky, diagram) // precompile shaders so frames appear without delay
viewer.draw(sky)                   // draw the figure centered on the canvas
viewer.draw(sky, diagram, 0.3)     // blend between figures: 0 is the first, 1 is the second
</script>
```

Key viewer methods and properties:

- **Drawing and lifecycle:** The viewer only renders when you call `draw`, so scrolling, sliders, or timers decide every frame. `draw` returns `true` while an animation runs or a frame is still pending. Call `draw(sky, sky, 0, seconds)` to control animation time manually, and `viewer.close()` to release GPU memory.
- **Inspecting and changing plots:** A loaded figure mirrors Makie's hierarchy (`content` holds blocks such as `Axis` and `LScene`, each with a `scene` and `plots`). Call `change` to update attributes on the next frame, and `await` GPU-only attributes such as `positions` to read back a copy:

```js
const [ax, space, flat] = sky.content                               // an Axis, an LScene, and an LScene with `cam2d!`
ax.scene.plots[0].change({ color: [1, 0, 0, 1], markersize: 12, visible: true })
ax.scene.plots[0].change({ positions: new Float32Array([0, 0, 1, 2]) })
ax.scene.plots[0].change({ linewidth: 3 })                          // on line plots
ax.scene.plots[0].change({ height: 0.5 })                           // parameters of a GPU shader by their Julia name
space.scene.change({ eyeposition: [4, 0, 2], lookat: [0, 0, 0] })   // 3D camera
flat.scene.change({ limits: [0, 10, -1, 1] })                       // flat scene: left, right, low, high

const points = await ax.scene.plots[0].positions                    // Float32Array: x, y, x, y, …
const [low, high] = await ax.scene.plots[0].dataLimits(0, 10)       // y range between x = 0 and x = 10 from the GPU
```

  Compound plots (such as `BarPlot`) expose their simpler component plots in `.plots`; change those directly. The limits and size of an `Axis` remain fixed in saved figures.

- **Streaming live data from JavaScript:** Save a figure with an empty plot and fixed limits, then push new points as they arrive (for instance over a `WebSocket`):

```julia
ax = Axis(fig[1, 1]; limits = (0, 10, -1, 1))
lines!(ax, Point2f[])
save("live.html", fig; folder = "figures")
```

```js
const live = await viewer.load('live.html'), line = live.content[0].scene.plots[0], points = []
socket.onmessage = ({ data }) => {
  points.push(...JSON.parse(data))                                  // x, y, x, y, …
  line.change({ positions: new Float32Array(points) })
  viewer.draw(live)
}
```

- **Camera controls:** `rotate`, `translate`, and `zoom` run Makie's own camera math compiled to WebAssembly, so the same numbers behave identically in JavaScript and Julia (where `camera = cameracontrols(scene)`):

| JavaScript | Julia |
|---|---|
| `scene.rotate(0.1, 0.2)` | `rotate_cam!(scene, camera, Vec3d(0.1, 0.2, 0))`, for a 3D scene |
| `scene.translate(1, 2)` | `translate_cam!(scene, camera, Vec3d(1, 2, 0))` |
| `scene.zoom(0.9)` | `zoom!(scene, 0.9)` |
| `scene.zoom([0.9, 1])` | `zoom!(scene, Vec2d(0.9, 1))`, for a flat scene: only x |

  Makie provides the last two methods only for 3D scenes; WgpuMakie adds them for flat scenes with `cam2d!`. In JavaScript, `zoom` also accepts a fixed anchor point in figure coordinates, and Julia can zoom at the cursor with `zoom!(scene, camera, 0.9, false, true)`.

  `scene.unit` gives the data width and height per figure unit, so `scene.translate(-right * scene.unit[0], -up * scene.unit[1])` pans with a pointer drag. For inertia after letting go:

```js
const drag = (right, up) => { scene.rotate(0.008 * up, -0.008 * right); viewer.draw(figure) }
function glide(right, up) {                                         // when the user lets go
  if (Math.hypot(right, up) < 0.1) return
  drag(right, up)
  requestAnimationFrame(() => glide(0.95 * right, 0.95 * up))
}
```

  In a cross-origin `iframe`, Safari throttles `requestAnimationFrame` to 30 FPS until the first tap or click. [`web/saved.js`](web/saved.js) includes a `later` helper that drives frames at 60 FPS from the start, along with complete mouse and touch handling you can use as a starting point.

### Live figures connected to Julia

If your web application keeps a Julia process running, a browser can act as a full interactive WgpuMakie screen where Makie updates axis ticks, layouts, and reactive `Observable`s in real time:

- On the Julia side, call `WgpuMakie.display_in_client(send, fig; size = (800, 600), screen_config...)`. Pass incoming client bytes to `WgpuMakie.receive!(screen, bytes)` and acknowledge applied messages with `WgpuMakie.confirm!(screen, count)` so Julia keeps updates flowing without outpacing the connection.
- On the browser side, import `openViewer` from `page.js` inside `WgpuMakie.web_viewer_folder()`.

See the docstrings of `WgpuMakie.display_in_client`, `WgpuMakie.receive!`, `WgpuMakie.confirm!`, and [`web/page.js`](web/page.js) for the full contract.

## How it works

Julia owns the figure description, layout, and Makie events; the viewer only draws what Julia describes. [StaticCompiler](https://github.com/tshort/StaticCompiler.jl) compiles the viewer (written in Julia) to a single native library backed by [wgpu-native](https://github.com/gfx-rs/wgpu-native) on desktop, and to WebAssembly backed by WebGPU in browsers. Neither binary contains the Julia runtime or garbage collector.

On Linux and Windows, windows run on a dedicated thread inside the native library, so they keep resizing, redrawing, and closing even while the REPL is busy or collecting garbage (Makie event handling like zooming still runs on Julia's main thread). On macOS, window events belong to the main thread, and the library thread only draws.

## Developing, building, and testing

To work on the viewer itself (`src/viewer` or `src/host`), develop WgpuMakie from a clone of this repository and build the viewer locally. WgpuMakie automatically loads your local build instead of the prebuilt artifact:

```bash
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl library          # desktop viewer (windows and images)
julia --project=gen/core gen/core/build.jl web              # web viewer (saved webpages and browser apps)
```

Rebuild after each change in `src/viewer` or `src/host`: WgpuMakie loads an existing local build without warning, and falls back to the prebuilt artifact if no local build is present.

### Tests

Run the test suite from the repository root:

```bash
julia --project=. -e 'using Pkg; Pkg.test()'
```

The workflow [`.github/workflows/test.yml`](.github/workflows/test.yml) also renders figures in Chromium and compares them against the desktop library.

To check the viewer with 10 million points (excluded from `Pkg.test()` because it takes minutes without a hardware GPU):

```bash
julia --project=. test/ten_million.jl
```

### Publishing a viewer release

To publish a new viewer, raise `version` in `Project.toml` and push to `main`. The workflow [`.github/workflows/build.yml`](.github/workflows/build.yml) builds the viewer for every supported platform, commits the updated `Artifacts.toml`, tags that commit with the version, and creates the GitHub release.

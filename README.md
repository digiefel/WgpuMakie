# WgpuMakie.jl


`WgpuMakie` is a GPU rendering backend for [Makie](https://makie.org/), Julia's plotting library. It can open interactive figures in desktop windows, save them as PNG or JPEG images, and even render them in web browsers—using `wgpu` on desktop and WebGPU in the browser.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/hero-morph-dark.webp">
    <source media="(prefers-color-scheme: light)" srcset="docs/pictures/hero-morph-light.webp">
    <img src="docs/pictures/hero-morph-light.webp" alt="Three coordinate curves turn into a scatter plot, form a trefoil knot, and its strands become a tunnel that ends in the name WgpuMakie" width="760">
  </picture>
</p>
<p align="center"><sub><a href="examples/10_trefoil.jl"><code>examples/10_trefoil.jl</code></a> draws this animation. Try live interactive figures on the <a href="https://digiefel.github.io/WgpuMakie/">website</a>.</sub></p>

- **Millions of points, full fidelity:** GPU-side culling, spike-preserving line simplification, and depth-sorted 3D transparency keep huge plots crisp and responsive on desktop and in the browser.
- **GPU transitions and simulations in Julia:** Morph smoothly between figure states with built-in transitions, or compile custom Julia element, pixel, and compute shaders straight to the GPU via `WebGPU.jl`.
- **Three modes on the web:** Export a self-contained HTML file (no server or Julia needed), embed scriptable figures in your own webpage (~58–97 kB gzipped renderer), or connect a browser to a running Julia process.
- **Drop-in Makie workflow:** Build plots with standard `Figure`, `Axis`, and `LScene` APIs—loading `WgpuMakie` activates it automatically.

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

## Documentation

WgpuMakie is a Makie backend. New to Makie? Start with [its docs](https://docs.makie.org/stable/tutorials/getting-started).

## Quick start

In Makie, you create a `Figure`, place a layout block inside it (such as a 2D `Axis` or a 3D `LScene`), and add plots to that block with functions like `lines!` and `scatter!`. Loading `WgpuMakie` automatically activates it as Makie's backend:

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

- **Options and backends:** Pass screen options (`title`, `size`, `visible`, `px_per_unit`, `scroll`, `toolbar`, `fps`, `folder`, `transition`) to `WgpuMakie.activate!`, `WgpuMakie.Screen`, `display`, or `save`. Call `WgpuMakie.activate!()` to switch back from another Makie backend.
- **One window or many:** As in GLMakie, `display(fig)` reuses the existing window. Call `display(WgpuMakie.Screen(), fig)` to open a separate window for `fig`.
- **Supported file formats:** `save` writes PNG, JPEG, and interactive HTML webpages (not SVG or PDF).
- **Examples:** [`examples/`](examples/README.md) contains standalone scripts demonstrating individual features, from every Makie primitive to 10 million points, 60 Hz streaming, and GPU particle simulations.

## Millions of points, full fidelity

WgpuMakie performs culling and thinning directly on the GPU so large plots stay responsive as you zoom and pan, both on desktop and in the browser:

- Dense 2D lines are simplified on the GPU while keeping single-sample spikes visible (see [`examples/03_large_scale_10m.jl`](examples/03_large_scale_10m.jl)).
- Dense scatter plots skip hidden markers and redundant overlapping markers in the same sub-pixel slot.

`WgpuMakie.data_limits(plot, left..right)` computes the bounding box of `plot` within an `x` range (`left..right`). For large or GPU-animated desktop plots, the GPU computes this directly from its buffers. Combined with `ax.finallimits`—a reactive `Observable` that updates whenever the visible axis range changes—the y axis can auto-scale to the visible data as you zoom along x:

```julia
xlimits = map(box -> (minimum(box)[1], maximum(box)[1]), ax.finallimits; ignore_equal_values = true)
on(xlimits) do (left, right)
    box = WgpuMakie.data_limits(plot, left..right)
    isfinite(widths(box)[2]) && ylims!(ax, minimum(box)[2], maximum(box)[2])
end
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/large-scale-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/pictures/large-scale-light.png">
  <img src="docs/pictures/large-scale-light.png" alt="A 10-million-point waveform showing all four single-sample spikes alongside 125x and 2,500x zooms whose y axes auto-scale via WgpuMakie.data_limits." width="820">
</picture>

### GPU depth-sorted 3D transparency

Semi-transparent 3D surfaces, meshes, and markers with `alpha < 1` are depth-sorted on the GPU—including across nested and interleaved plots—so overlapping layers blend cleanly by default:

```julia
using WgpuMakie

function ring(a, b, rt; perm = (1, 2, 3), nu = 140, nv = 40)
    u = range(0, 2π; length = nu)
    v = range(0, 2π; length = nv)
    tx, ty = -a .* sin.(u), b .* cos.(u)
    len = hypot.(tx, ty)
    nx, ny = ty ./ len, -tx ./ len
    coords = (
        a .* cos.(u) .+ rt .* nx .* cos.(v)',
        b .* sin.(u) .+ rt .* ny .* cos.(v)',
        fill(0.0, nu) .+ rt .* sin.(v)',
    )
    return coords[perm[1]], coords[perm[2]], coords[perm[3]]
end

# Three interlocking translucent Borromean rings (depth-sorted across separate plots)
fig = Figure(size = (520, 460))
sc = LScene(fig[1, 1]; show_axis = false)
colors = (RGBAf(0.12, 0.42, 0.90, 0.58), RGBAf(0.90, 0.34, 0.14, 0.58), RGBAf(0.06, 0.64, 0.52, 0.58))
for (perm, col) in zip(((1, 2, 3), (3, 1, 2), (2, 3, 1)), colors)
    X, Y, Z = ring(1.65, 0.78, 0.21; perm)
    surface!(sc, X, Y, Z; color = fill(col, size(X)), shading = true, specular = Vec3f(0.45), shininess = 36f0)
end
display(fig)
```

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/transparency-3d-dark.png">
  <source media="(prefers-color-scheme: light)" srcset="docs/pictures/transparency-3d-light.png">
  <img src="docs/pictures/transparency-3d-light.png" alt="Left: a translucent shaded trefoil knot nested inside a crystal-clear toroidal glass shell. Right: three interlocking translucent shaded Borromean rings in blue, coral, and teal, all depth-sorted on the GPU." width="820">
</picture>

## GPU transitions and simulations in Julia

### Transitions

`play!` smoothly animates a figure from its current state to a new state on the GPU, so transitions stay fluid even while Julia is busy. WgpuMakie includes four built-in transitions under `Shaders` (no extra packages needed):

- `Shaders.Fade`: cross-fades plots that appear, disappear, or cannot be interpolated directly.
- `Shaders.Shrink`: shrinks lines, markers, and text.
- `Shaders.Melt`: morphs one text label into another (or writes it in when no previous text exists).
- `Shaders.Write`: draws the outline of text like a pen, then fills it.

With `WebGPU.jl` loaded, you can also write custom `Transition` functions in Julia that run on the GPU for every element (`elements`) or every pixel (`pixels`):

```julia
using WgpuMakie, WebGPU
using WgpuMakie: Shader, Shaders, Transition, play!

# A wavefront sweeps left to right: each marker glides into place
# while a warm highlight passes across it.
wave(moment, i, n) = clamp((moment - 0.45f0 * Float32(i - 1) / Float32(n - 1)) / 0.55f0, 0.0f0, 1.0f0)

function sweep(before, after, moment, i)
    t = wave(moment, i, length(before.positions))
    s = t * t * (3 - 2t)
    from, to = before.positions[i], after.positions[i]
    return (; positions = (1 - s) * from + s * to + Vec3f(0, 0.08f0 * sinpi(s), 0))
end

function highlight(now, moment, i)
    t = wave(moment, i, now.count)
    r2 = now.within[1]^2 + now.within[2]^2
    glow = sinpi(t) * max(1 - r2, 0.0f0)
    gold = Vec4f(1.0f0, 0.72f0, 0.18f0, now.color[4])
    return (1 - glow) * now.color + glow * gold
end

x = range(0, 10; length = 45)
fig = Figure(size = (300, 225))
ax = Axis(fig[1, 1]; title = "Measured", limits = (-0.5, 10.5, -1.8, 1.8))
points = scatter!(ax, x, sin.(x) .+ 0.35 .* randn(45); markersize = 8, color = :slategray)
display(fig)

shader = Shader(
    Makie.Text => Shaders.Melt,
    points => Transition(elements = sweep, pixels = highlight, parameters = (; count = length(x))),
)
play!(fig, shader; duration = 1.2) do
    points[2] = sin.(x)
    points.color = :royalblue
    ax.title = "Fitted"
end
```

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/pictures/transition-dark.gif">
    <source media="(prefers-color-scheme: light)" srcset="docs/pictures/transition-light.gif">
    <img src="docs/pictures/transition-light.gif" alt="A golden wavefront sweeps left to right across noisy slategray points, gliding them into a royalblue sine curve while the title melts from Measured into Fitted." width="520">
  </picture>
</p>

You can also transition automatically whenever a window or webpage displays a new figure (without this setting, the new figure appears immediately):

```julia
WgpuMakie.activate!(transition = 0.3)
display(fig)
display(next_fig)
```

Transitions and animations also run in the videos of Makie's `record`, at their own speed however long each frame takes to draw:

```julia
record(fig, "fitted.mp4", 1:100; framerate = 50) do frame
    frame == 26 && play!(() -> points[2] = sin.(x), fig, shader; duration = 1.2)
end
```

### Continuous GPU simulations

For continuous GPU simulations, use `Animation` instead of `Transition` and start it without a `do` block: `animation = play!(fig, Shader(plot => Animation(...)))`. The simulation runs entirely on the GPU until you call `close(animation)`.

Animations support persistent GPU `state` arrays, initialization passes (`start`), live `Observable` `parameters`, and atomic scatter-add passes with `Each` and `Add`. Below is [`examples/08_fluid.jl`](examples/08_fluid.jl)—a million-particle lattice Boltzmann wind tunnel written purely in Julia and executed on the GPU:

<p align="center">
  <img src="docs/pictures/wind-tunnel.gif" alt="One million particles swirling in a Kármán vortex street behind a cylinder, simulated entirely on the GPU with Julia compute shaders." width="720">
</p>

Also see [`examples/09_blob.jl`](examples/09_blob.jl) for a million-particle 3D fluid blob. The docstrings of `WgpuMakie.Shader`, `WgpuMakie.Shaders`, `WgpuMakie.Transition`, and `WgpuMakie.Animation` document every argument and GPU constraint (such as using 32-bit floats like `0.5f0`).

## Figures on the web

There are three ways to put a WgpuMakie figure in a browser, depending on whether you want a standalone file, custom webpage control, or full Julia interactivity.

### Self-contained HTML file

`save` writes a single `.html` file that needs neither Julia nor a web server:

```julia
save("points.html", fig; title = "Ten points")
```

The file bundles the figure data, the viewer, and a PNG fallback. The viewer scales to fill the window and stays sharp at any size.

Without Julia running, the reader can:

- Rotate, pan, and zoom 3D `LScene` views with a mouse or touch.
- Pan and zoom 2D camera scenes (`LScene` or `Scene` with `cam2d!`): left-drag zooms to a rectangle (like a Makie `Axis`), right-drag pans, touch pans with one finger (hold briefly to rectangle-zoom) and pinches with two, and double-clicking resets the view.
- Watch `Animation`s running continuously on the GPU.

The file holds the figure as it is when you call `save`, so what a loop in your script does to the figure afterwards is not in it. To save a movement, give the plot an `Animation`, or save the figure before and after a `play!` and [draw the moments between the two](#scriptable-figures-in-your-own-webpage).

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

`save` writes `viewer.js` and the large arrays into `figures/`. The viewer includes only the code those figures need—about 58 kB for lines and text, up to 97 kB for figures that use every feature—and saving another figure into the same folder adds whatever else it needs so all figures keep sharing one viewer. Figures with identical arrays share the same files on disk and the same memory on the GPU. Each `.html` file still opens on its own, though it now needs a web server because browsers block local file fetches.

Your webpage can draw both figures onto a single canvas:

```html
<canvas id="canvas" width="1200" height="900"></canvas>
<script type="module">
import { open } from './figures/viewer.js'

const viewer = await open(document.getElementById('canvas'))
const sky = await viewer.load('sky.html')
const diagram = await viewer.load('diagram.html')

await viewer.compile(sky, diagram) // precompile shaders so frames appear without delay
viewer.draw(sky)                   // draw the figure centered on the canvas
viewer.draw(sky, diagram, 0.3)     // blend between figures: 0 is the first, 1 is the second
</script>
```

#### Drawing and lifecycle

The viewer only renders when you call `draw`, so scrolling, sliders, or timers decide every frame. `draw` returns `true` while an animation runs or a frame is still pending. Call `viewer.draw(sky, sky, 0, seconds)` to control animation time manually, and `viewer.close()` to release GPU memory.

#### Inspecting and changing plots

A loaded figure mirrors Makie's hierarchy (`content` holds blocks such as `Axis` and `LScene`, each with a `scene` and `plots`). Call `change` to update attributes on the next frame, and `await` GPU-only attributes such as `positions` to read back a copy:

```js
const [ax, space, flat] = sky.content                               // an Axis, an LScene, and an LScene with `cam2d!`
const plot = ax.scene.plots[0]
plot.change({ color: [1, 0, 0, 1], markersize: 12, visible: true })
plot.change({ positions: new Float32Array([0, 0, 1, 2]) })          // [x1, y1, x2, y2, ...]
plot.change({ linewidth: 3 })                                       // on line plots
plot.change({ height: 0.5 })                                        // parameters of a GPU shader by their Julia name
space.scene.change({ eyeposition: [4, 0, 2], lookat: [0, 0, 0] })   // 3D camera
flat.scene.change({ limits: [0, 10, -1, 1] })                       // 2D camera: [left, right, bottom, top]

const points = await plot.positions                                 // Float32Array: [x1, y1, x2, y2, ...]
const [low, high] = await plot.dataLimits(0, 10)                    // y range between x = 0 and x = 10 from the GPU
```

Compound plots (such as `BarPlot`) expose their simpler component plots in `.plots`; change those directly. The limits and size of an `Axis` remain fixed in saved figures.

#### Streaming live data from JavaScript

Save a figure with an empty plot and fixed limits, then push new points as they arrive (for instance over a `WebSocket`):

```julia
ax = Axis(fig[1, 1]; limits = (0, 10, -1, 1))
lines!(ax, Point2f[])
save("live.html", fig; folder = "figures")
```

```js
const live = await viewer.load('live.html')
const line = live.content[0].scene.plots[0]
const points = []
socket.onmessage = ({ data }) => {
  points.push(...JSON.parse(data))                                  // [x1, y1, x2, y2, ...]
  line.change({ positions: new Float32Array(points) })
  viewer.draw(live)
}
```

#### Camera controls

`rotate`, `translate`, and `zoom` move the camera as Makie does, so the same numbers give the same view in JavaScript and Julia (where `camera = cameracontrols(scene)`):

| JavaScript | Julia |
|---|---|
| `scene.rotate(0.1, 0.2)` | `rotate_cam!(scene, camera, Vec3d(0.1, 0.2, 0))` (3D scenes) |
| `scene.translate(1, 2)` | `translate_cam!(scene, camera, Vec3d(1, 2, 0))` |
| `scene.zoom(0.9)` | `zoom!(scene, 0.9)` |
| `scene.zoom([0.9, 1])` | `zoom!(scene, Vec2d(0.9, 1))` (2D scenes: zoom x only) |

Makie provides `translate_cam!` and `zoom!` only for 3D scenes; WgpuMakie adds them for flat scenes with `cam2d!`. In JavaScript, `zoom` also accepts a fixed anchor point in figure coordinates, and Julia can zoom at the cursor with `zoom!(scene, camera, 0.9, false, true)`.

`scene.unit` gives the data width and height per figure unit, so `scene.translate(-right * scene.unit[0], -up * scene.unit[1])` pans with a pointer drag. For inertia after letting go:

```js
const drag = (right, up) => {
  scene.rotate(0.008 * up, -0.008 * right)
  viewer.draw(figure)
}
function glide(right, up) {                                         // when the user lets go
  if (Math.hypot(right, up) < 0.1) return
  drag(right, up)
  requestAnimationFrame(() => glide(0.95 * right, 0.95 * up))
}
```

In a cross-origin `iframe`, Safari throttles `requestAnimationFrame` to 30 FPS until the first tap or click. [`web/saved.js`](web/saved.js) includes a `later` helper that drives frames at 60 FPS from the start.

`viewer.control(figure, later)` handles the mouse, fingers and keys, as in the webpages that `save` writes. `later` is your function that draws the figure. The buttons, keys and speeds are those that the camera has in Julia, for example with `cam3d!(scene; rotation_button = Mouse.right, mouse_zoomspeed = 0.5)`, and `scene.controls` has them by the same names. Only `reposition_button` has no effect.

### Live figures connected to Julia

If your web application keeps a Julia process running, a browser can act as a full interactive WgpuMakie screen where Makie updates axis ticks, layouts, and reactive `Observable`s in real time:

- On the Julia side, create a screen with `screen = WgpuMakie.Screen(send; screen_config...)` and call `display(screen, fig)` (and `display(screen, next_fig)` to update or transition to another figure). Pass incoming client bytes to `WgpuMakie.receive!(screen, bytes)`, acknowledge applied messages with `WgpuMakie.confirm!(screen, count)`, and call `close(screen)` to stop updates.
- On the browser side, import `openViewer` from `window.js` inside `WgpuMakie.web_viewer_folder()`.

See the docstrings of `WgpuMakie.Screen`, `WgpuMakie.receive!`, `WgpuMakie.confirm!`, and [`web/window.js`](web/window.js) for the full contract.

## Desktop window controls

Moving the pointer over a WgpuMakie window reveals a compact corner toolbar (works with mouse or touch; set `toolbar = false` to hide it):

- **Zoom / pan** (default): Drag to zoom to a rectangle, right-drag to move, scroll to zoom (or pan with `scroll = :pan`), hold `x` or `y` to restrict zoom or pan to one axis, and Ctrl+click (`Cmd+click` on macOS) to reset the view.
- **Select points:** Drag a rectangle to highlight points in an axis and see a summary of the count and x/y ranges.
- **Tooltips:** Inspect the coordinates and values of the point under the pointer (respecting Makie's `inspector_label` attribute).

`WgpuMakie.selection(figure)` is an observable that holds the rectangle of **Select points**, for example to show the selected part in another figure:

```julia
on(WgpuMakie.selection(figure)) do selected
    isnothing(selected) || println(selected.limits)
end
```

It is `nothing` while nothing is selected. If you set it, the figure shows the new rectangle.

Pass `fps = true` to `WgpuMakie.activate!` or `display` to show the live frame rate overlay while zooming or scrolling.

## How it works

Julia owns the figure description, layout, and Makie events; the viewer only draws what Julia describes. [StaticCompiler](https://github.com/tshort/StaticCompiler.jl) compiles the viewer (written in Julia) to a single native library backed by [wgpu-native](https://github.com/gfx-rs/wgpu-native) on desktop, and to WebAssembly backed by WebGPU in browsers. Neither binary contains the Julia runtime or garbage collector.

On Linux and Windows, windows run on a dedicated thread inside the native library, so they keep resizing, redrawing, and closing even while the REPL is busy or collecting garbage (Makie event handling like zooming still runs on Julia's main thread). On macOS, window events belong to the main thread, and the library thread only draws.

## Developing, building, and testing

To modify the viewer itself (`src/viewer` or `src/host`), clone this repository, use `Pkg.develop` on the clone, and build the viewer locally. WgpuMakie automatically loads your local build instead of the prebuilt artifact:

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

To publish a new viewer, bump `version` in `Project.toml` and push to `main`. The workflow [`.github/workflows/build.yml`](.github/workflows/build.yml) builds the viewer for every supported platform, commits the updated `Artifacts.toml`, tags that commit with the version, and creates the GitHub release.

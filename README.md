# WgpuMakie.jl

`WgpuMakie` is a Makie backend that draws figures with `wgpu`, in a window on screen, into image
files, or in a webpage with WebGPU. It draws 2D and 3D plots, and it has an editor for the plot
and its layout, which stays open beside the figure.

```julia
using WgpuMakie
WgpuMakie.activate!()

fig = scatter(1:10, rand(10))
display(fig)              # opens a window
save("points.png", fig)
```

As in GLMakie, `display` shows each new figure in the window that is already open, which draws it
at once. `display(WgpuMakie.Screen(), fig)` opens a window of its own for `fig`.

The *viewer*, the library that draws the figure, comes prebuilt: Pkg installs it with
WgpuMakie, for macOS on Apple silicon, Linux on x86-64 and Windows on x86-64. It is written in Julia. WgpuMakie also
has an older one in Rust, for `viewer = :rust`. To work on the code of either, develop WgpuMakie from a clone of this
repository and build the viewers there. WgpuMakie then loads those builds in place of the prebuilt ones:

```bash
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl library          # the viewer in windows and image files
julia --project=gen/core gen/core/build.jl web              # the web viewer, with what saved webpages need

# The same two in Rust
cd crates && cargo build --release -p wgpu-makie-library   # the viewer in windows and image files
sh web/build.sh
```

Rebuild after each change in `src/viewer` or `src/host`, or to the Rust code: WgpuMakie loads an old build without a warning, and
with no build it loads the prebuilt viewer.

To publish new viewers, raise the version in `Project.toml` and push it to `main`. The workflow
`.github/workflows/build.yml` then builds the viewers, commits the `Artifacts.toml` that names them,
tags that commit with the version and publishes the release.

[`examples/`](examples/README.md) shows one feature in each script, from 2D lines to 10 million
points, live streaming at 60 Hz, annotations and the editor.

The editor needs [Grafico](https://github.com/digiefel/Grafico), which runs its edits. Each figure of a
Grafico plot has an editor: open it with the button in the toolbar of the window. For any other Makie
figure, call `Grafico.editor(fig)` first. The editor changes the layers, the scales, the theme and the
legend of a Grafico plot, and shows the code of the plot after each edit. The edits
are the steps of a timeline, as in an animation: `Grafico.seek!(Grafico.timeline(fig), 0)` shows the
figure from before the first one.

Grafico also has the editor as a figure made of Makie blocks. Its panel opens in a window of
its own: `display(Grafico.plot_editor(fig))`. Ctrl+Z takes back the last edit there.

<img src="docs/pictures/style.png" alt="A Grafico plot, and the panel with its themes and an open color picker" width="700">

## A figure in a webpage

`save` also writes a figure as a webpage:

```julia
save("points.html", fig; title = "Ten points")
```

The webpage is one file, which needs neither Julia nor a web server. It holds the figure, the viewer that draws it, and a picture of the figure.
The viewer draws the figure as large as the window allows, and sharp at any size. The reader can turn, move and zoom the 3D scenes of
`LScene`, and move and zoom flat scenes with `cam2d!`, with a mouse or with fingers. A double click shows a scene as it was saved.
An `Axis` or `Axis3` stays as it was saved, because only Makie can compute its new ticks after a zoom or a turn.

To show the figure inside another webpage, put both files on the same website, and give the frame the width and height of the figure:

```html
<iframe src="points.html" title="Ten points" style="width: 100%; aspect-ratio: 600 / 450; border: 0" loading="lazy"></iframe>
```

The viewer draws with WebGPU, which browsers allow in files on the computer and on websites with `https`. Where it is missing, the webpage shows
the picture. The setting `px_per_unit` of `save` chooses how many pixels the picture has.

### Figures in your own webpage

A webpage can also draw saved figures itself, for example to go from one to the next as the reader scrolls. Save them with a `folder`:

```julia
save("sky.html", sky; folder = "figures")
save("diagram.html", diagram; folder = "figures")
```

`save` puts the viewer into this folder, and the large arrays of the figures. Figures with equal arrays share their files, and on one canvas also
the memory of the graphics card. Each of the two webpages still shows its figure, but needs a web server, because browsers load no files from the disk.
Your webpage draws both on one canvas:

```html
<canvas id="canvas" width="1200" height="900"></canvas>
<script type="module">
import { open } from './figures/viewer.js'

const viewer = await open(document.getElementById('canvas'))
const sky = await viewer.load('sky.html'), diagram = await viewer.load('diagram.html')

viewer.draw(sky)                   // the figure, in the middle of the canvas
viewer.draw(sky, diagram, 0.3)     // a moment on the way from one to the other: 0 is the first, and 1 the second
</script>
```

The webpage sets the size of the canvas. The figure is then as large as it fits, and its background fills the rest.

The viewer draws only when the webpage calls `draw`, so the webpage decides what a scroll, a slider or the time does. `draw` returns true while an animation
runs, and the webpage then draws again in the next frame. `draw(sky, sky, 0, seconds)` sets the time of the animations, which pause while it
stays the same.

The first picture of a figure needs new shaders, and until they are ready, the canvas keeps the picture before. `await viewer.compile(sky, diagram)` compiles them all beforehand, also those for the moments between the two.

A loaded figure has the same structure as in Makie. `content` has its blocks, such as an `Axis` or an `LScene`, and each of these has a `scene` with its `plots`.
`change` gives a scene or a plot other values, which the next picture shows:

```js
const [ax, space, flat] = sky.content                               // an Axis, an LScene, and an LScene with `cam2d!`
ax.scene.plots[0].change({ color: [1, 0, 0, 1], markersize: 12 })
ax.scene.plots[0].change({ positions: new Float32Array([0, 0, 1, 2]) })
space.scene.change({ eyeposition: [4, 0, 2], lookat: [0, 0, 0] })   // the camera
flat.scene.change({ limits: [0, 10, -1, 1] })                       // left, right, low and high
```

A plot with an animation, or with a [transition of your own](#figures-that-move), also takes the parameters of its functions, by the names that they
have in Julia:

```js
ax.scene.plots[0].change({ height: 0.5 })
```

A plot also shows its present values, such as `ax.scene.plots[0].markersize`. Values of all points, such as `positions`, are only on the graphics
card, and `await` gives the webpage a copy, also of points that an animation has moved:

```js
const points = await ax.scene.plots[0].positions                    // a Float32Array: x, y, x, y, …
```

A plot such as a `BarPlot` consists of simpler ones, which are in its `plots`,
and the webpage changes those.

`dataLimits` gives the lowest and the highest y of a plot between two values of x, so that a view can follow the data as the reader zooms. The
answer comes from the graphics card, one or two pictures later:

```js
const [low, high] = await ax.scene.plots[0].dataLimits(0, 10)
```

New data can also come from the webpage. Save the figure with an empty plot and fixed limits:

```julia
ax = Axis(fig[1, 1]; limits = (0, 10, -1, 1))
lines!(ax, Point2f[])
save("live.html", fig; folder = "figures")
```

Whenever new points arrive, for example through a `WebSocket`, give the plot all of its points:

```js
const live = await viewer.load('live.html'), line = live.content[0].scene.plots[0], points = []
socket.onmessage = ({ data }) => {
  points.push(...JSON.parse(data))                                  // x, y, x, y, …
  line.change({ positions: new Float32Array(points) })
  viewer.draw(live)
}
```

### Turn, move and zoom

A scene has three functions that move its camera. They run Makie's own code, so the same numbers do the same in Julia, where `camera` is
`cameracontrols(scene)`:

| JavaScript | Julia |
|---|---|
| `scene.rotate(0.1, 0.2)` | `rotate_cam!(scene, camera, Vec3d(0.1, 0.2, 0))`, for a 3D scene |
| `scene.translate(1, 2)` | `translate_cam!(scene, camera, Vec3d(1, 2, 0))` |
| `scene.zoom(0.9)` | `zoom!(scene, 0.9)` |
| `scene.zoom([0.9, 1])` | `zoom!(scene, Vec2d(0.9, 1))`, for a flat scene: only x |

Makie has the last two only for 3D scenes, and WgpuMakie adds them for flat scenes with `cam2d!`. JavaScript can also give `zoom` the point of the
figure that stays where it is, and Julia takes the place of the mouse with `zoom!(scene, camera, 0.9, false, true)`.

Each function is one step, and your code decides which steps a movement of the user makes. For example, a drag with inertia in JavaScript, where `right` and
`up` are the last movement of the pointer in units of the figure:

```js
const drag = (right, up) => { scene.rotate(0.008 * up, -0.008 * right); viewer.draw(figure) }
function glide(right, up) {                                         // when the user lets go
  if (Math.hypot(right, up) < 0.1) return
  drag(right, up)
  requestAnimationFrame(() => glide(0.95 * right, 0.95 * up))
}
```

`scene.unit` has the width and the height in the data that one unit of the figure shows, so `scene.translate(-right * scene.unit[0], -up * scene.unit[1])`
moves a scene with the pointer. The script of the webpage that `save` writes, `web/saved.js`, does all this for the mouse and for fingers, and is a
good start for your own.

The limits and the size of an `Axis` can't change in a saved figure, since Makie computes its ticks and its layout in Julia.

## The limits of the data in view

`data_limits(plot, left..right)` gives the box around the part of a plot between two values of x. With it, the y axis can follow the data as you
zoom along x, also with millions of points, because the graphics card finds the box:

```julia
xlimits = map(box -> (minimum(box)[1], maximum(box)[1]), ax.finallimits; ignore_equal_values = true)
on(xlimits) do (left, right)
    box = Makie.data_limits(plot, left..right)
    isfinite(widths(box)[2]) && ylims!(ax, minimum(box)[2], maximum(box)[2])
end
```

<img src="docs/pictures/data-limits.png" alt="A line of a million points, a part of 40,000 and a part of 1,000. In each, the y axis has the limits of the points in view" width="800">

## Figures that move

`play!` turns a figure into its next version. A *shader*, a function that the graphics card runs, says how each plot gets there.
WgpuMakie brings some, such as `Shaders.Write`, and with WebGPU.jl you can write others in Julia:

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

An `Animation` in place of the `Transition` moves a plot without end: see `examples/11_fluid.jl`. The docstrings of `WgpuMakie.Shader`,
`WgpuMakie.Transition` and `WgpuMakie.Animation` say what the functions get and return.

## How it runs

Julia keeps the figure, and the viewer draws it. [StaticCompiler](https://github.com/tshort/StaticCompiler.jl) compiles the
viewer to one file for the desktop, which draws with the library of [wgpu-native](https://github.com/gfx-rs/wgpu-native), and
to one for webpages. Neither contains Julia or its garbage collector, so other programs can use the viewer too.

On Linux and Windows the windows have a thread of the library, so they follow their size, show their figure and close while the
REPL computes or collects garbage. Makie answers the user on Julia's main thread, so zooming waits for the REPL. On macOS, the
windows wait for the main thread, and the thread of the library only draws.

Pkg installs the web viewers too. `WgpuMakie.web_viewer_folder()` gives the folder of the one in Julia, and a webpage
imports `openViewer` from its `page.js`. With `viewer = :rust`, it gives the folder of the other one, with `viewer.js`.

## The viewer in Rust

With `viewer = :rust`, the viewer is the library `wgpu_makie_viewer`, which Julia loads into its own process. Julia hands it messages by calling its C functions: each
message starts with its length in 4 bytes, little-endian, and holds MessagePack. The viewer replies
with messages of the same form, which wait in a queue until Julia takes them.

The viewer reads each array of 4 KiB or more, such as the positions of a scatter plot, where Julia
keeps it: the message holds the array's address, its length and a *share*, a number that names
the array. Julia keeps the array, unchanged, until the viewer stops drawing it and gives the share
back; `WgpuMakie.shared_bytes()` tells how much Julia keeps this way. For a scatter plot of a
million points, this takes the viewer's own copies from 28 MB to 2 MB and the first frame from
85 ms to 55 ms. A viewer in a client or a webpage gets the bytes of the arrays in the message.

```text
┌──────────────────────────┐   wm_send: MessagePack       ┌──────────────────────────────┐
│ Julia                    │ ───────────────────────────► │ the figure's drawing thread  │
│ the figure, Observables, │   plots, camera, changes     │ GPU drawing, picking, editor │
│ the REPL                 │ ◄─────────────────────────── │                              │
└──────────────────────────┘   wm_take: clicks, edits     └──────────────▲───────────────┘
                                                                         │ mouse, keys, size
                                                          ┌──────────────┴───────────────┐
                                                          │ the event loop's thread      │
                                                          │ owns every window            │
                                                          └──────────────────────────────┘
```

Julia never touches a window or the GPU: its calls only put a message into a queue or take one out,
so any Julia thread may make them. Each figure has a *drawing thread*, a thread of the viewer that
keeps the figure and draws its frames, and it wakes Julia through libuv when a reply waits. One more
thread runs the event loop, which owns the windows and passes their mouse, key and size events to
the drawing threads. On Linux and Windows the event loop has a thread of its own, so a long
computation or a garbage collection in Julia never stops a window. On macOS a window's events must
be handled on the main thread, which is the REPL's: a task there hands them to the viewer every
2 ms, as GLMakie does for its windows. While that thread is busy, a window on macOS gets no events,
but its figure still draws every change that Julia sends from another thread. The same messages
reach a viewer in a desktop client or a webpage.

## The Rust crates

The viewer is a set of crates in [`crates/`](crates/):

| Crate | What it does |
|---|---|
| `wgpu-makie-proto` | the messages: Makie's plot types, scenes, cameras and editor state; no GPU or system code |
| `wgpu-makie-scene` | the scene of a figure: cameras, axis ticks, hit testing, linked axes, simplified lines for very many points |
| `wgpu-makie-render` | drawing with `wgpu`: lines, markers, meshes, surfaces, volumes, and a picking pass that tells which plot is under the pointer |
| `wgpu-makie-editor` | the editor's panels and tools, drawn with `egui` |
| `wgpu-makie-svg` | the figure as an SVG, which goes away with these crates |
| `wgpu-makie-native` | the windows of the viewer, one event loop for all of them, a drawing thread for each figure, and drawing without a window for `save` |
| `wgpu-makie-library` | the viewer as the C library `wgpu_makie_viewer`, which Julia loads |
| `wgpu-makie-embed` | the viewer without a window of its own, for an application that gives it one |
| `wgpu-makie-web` | the viewer compiled to WebAssembly, which draws with WebGPU in a webpage |

To build the web viewer in Rust in a clone, run [`web/build.sh`](web/build.sh), as shown above. It
needs the `wasm32-unknown-unknown` Rust target and `wasm-bindgen-cli` at the version in
`crates/Cargo.lock`.

## Tests

`julia --project=. -e 'using Pkg; Pkg.test()'` runs the tests from this folder. They include
`test/web.jl`, which runs on macOS only: it opens a figure of the web viewer in Chrome for Testing,
and checks the size of the viewer and how fast the webpage shows the figure against target limits.
You can also run it alone with
`julia --project=. test/web.jl`.

`julia --project=. test/ten_million.jl` checks the Julia viewer with plots of 10 million points. `Pkg.test` leaves it out, because
it takes minutes without a graphics card.

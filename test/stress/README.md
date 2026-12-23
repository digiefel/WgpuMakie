# Stress plots

These 45 plots try to break the renderer. Each one looks like a plot from a laboratory or a company,
but it has more data, harder numbers or faster changes than most. The tests of the package don't run them.

- `plots.jl` holds the plots. For each one, it says what the plot shows and what it attacks.
- `run.jl` draws them without a window, compares the pictures, and prints one line for each plot.

Run all blocks from the root of this repository, in this order.

## 1. Only on Linux: install what is missing

On a computer without a screen, such as a server, install a display server, the program that gives the viewer
a screen to connect to. The viewer is the Rust library that draws the figures.

```bash
sudo apt-get update && sudo apt-get install -y xvfb libxkbcommon-x11-0
```

On a computer without a graphics card, install *lavapipe*, a graphics driver that does the work of a graphics card
on the processor. It is part of Mesa, the usual collection of graphics drivers on Linux.

```bash
sudo apt-get update && sudo apt-get install -y mesa-vulkan-drivers
```

## 2. Build the viewer

This needs [Rust](https://rustup.rs). Build again after each change to the Rust code.

```bash
(cd crates && cargo build --release -p wgpu-makie-library)
```

## 3. Start Julia

`@temp` is an environment that Julia deletes when it exits.

```bash
julia --project=@temp
```

On a computer without a screen, use this line instead:

```bash
xvfb-run -a julia --project=@temp
```

Then paste this into Julia:

```julia
using Pkg
Pkg.develop(path = ".")
Pkg.add(["Makie", "CairoMakie"])
include("test/stress/run.jl")
```

## 4. Compare the pictures

```julia
stress_test()                                   # all plots, about 10 minutes with lavapipe
```

```julia
stress_test("terrain", "swarm")                 # some of them
```

```julia
stress_test("terrain"; size = 10, pixels = 2)   # more points and pixels, for a graphics card
```

| Option | What it does |
|---|---|
| `size = 10` | uses 10 times as many points |
| `pixels = 2` | draws 2 x 2 pixels for each unit of the figure |
| `folder = "/tmp/pictures"` | saves the pictures of failures there |
| `julia = true` | also draws the plots with the Julia viewer |
| `keep = true` | also saves a picture of each step |

A plot moves in steps, and its data, settings or view change from one step to the next. After each step, `run.jl`
compares its picture with one or more others:

- `fresh`: a new figure in a new screen, with the same data
- `split`: the same figure with each large plot cut into several small ones, for which the renderer doesn't leave out hidden pieces
- `cairo`: the same figure drawn by CairoMakie. The other comparisons set WgpuMakie against itself, so they miss a
  fault that is in every picture, such as a wrong colour.
- `check`: a test of the picture written for that plot
- `julia`: with the option `julia = true`, the Julia viewer's picture of the same figure against the Rust viewer's. In
  `marker_zoo`, they differ because the Rust viewer, like GLMakie, makes the stroke and glow of a stretched marker wider on
  its long side. The Julia viewer gives them the width that the plot asks for, as CairoMakie does. In `brain_scan`, they
  differ because the Rust viewer draws smoke denser than GLMakie does, and the surfaces of `contour!` without light. The
  Julia viewer draws both like GLMakie.
- `julia-fresh`: the same picture of the Julia viewer against that of one that starts anew

In a line about a failure, `fresh` and `split` stand for the first frame after a step, and `fresh2` and `split2` for the
second one. The saved picture shows from left to right what the figure shows, what it should show, and
where they differ. `stress_test` returns the number of plots that failed.

## 5. Look at a plot in a window

This works in the same Julia session. A plot with steps moves through them while the window is open.

```julia
stress_plots()                               # print all names
```

```julia
show_plot("rolling_signal"; seconds = 0.1)
```

```julia
show_plot("star_catalogue"; size = 10)
```

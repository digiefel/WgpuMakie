# Stress plots

These 44 plots try to break the renderer. Each one looks like a plot from a laboratory or a company,
but it has more data, harder numbers or faster changes than most. The tests of the package don't run them.

- `plots.jl` holds the plots. For each one, it says what the plot shows and what it attacks.
- `run.jl` draws them without a window, compares the pictures, and prints one line for each plot.

## Set up

Make an environment with this checkout, Makie and CairoMakie, and build the viewer, the Rust library that draws
the figures:

```bash
julia --project=/tmp/stress -e 'using Pkg; Pkg.develop(path = pwd()); Pkg.add(["Makie", "CairoMakie"])'
(cd crates && cargo build --release -p wgpu-makie-library)
```

On Linux, the viewer needs a display server even when it draws without a window. `xvfb-run` provides one. A computer
without a graphics card also needs Mesa's software driver, lavapipe:

```bash
sudo apt-get install -y xvfb libxkbcommon-x11-0 mesa-vulkan-drivers
export VK_ICD_FILENAMES=/usr/share/vulkan/icd.d/lvp_icd.json
xvfb-run -a julia --project=/tmp/stress test/stress/run.jl
```

If a computer has a graphics card, leave out the `export` line. SwiftShader, another software driver, draws wrong pixels at the
edges of thin 3D boxes, so `crystal_grains` and `orbiting_cells` fail with it.

## Compare the pictures

```bash
julia --project=/tmp/stress test/stress/run.jl                        # all plots, about 10 minutes with lavapipe
julia --project=/tmp/stress test/stress/run.jl terrain swarm          # some of them
julia --project=/tmp/stress test/stress/run.jl --size=10 --pixels=2   # for a graphics card
```

| Option | What it does |
|---|---|
| `--size=10` | uses 10 times as many points |
| `--pixels=2` | draws 2 x 2 pixels for each unit of the figure |
| `--folder=/tmp/pictures` | saves the pictures of failures there |
| `--keep` | also saves a picture of each step |

A plot moves in steps, and its data, settings or view change from one step to the next. After each step, `run.jl`
compares its picture with one or more others:

- `fresh`: a new figure in a new screen, with the same data
- `split`: the same figure with each large plot cut into several small ones, for which the renderer doesn't leave out hidden pieces
- `cairo`: the same figure drawn by CairoMakie
- `check`: a test of the picture written for that plot

In a line about a failure, `fresh` and `split` stand for the first frame after a step, and `fresh2` and `split2` for the
second one. The saved picture shows from left to right what the figure shows, what it should show, and
where they differ. The exit code is 1 if a plot fails.

## Look at a plot in a window

A plot with steps moves through them while the window is open.

```julia
using WgpuMakie
WgpuMakie.activate!()
include("test/stress/plots.jl")
stress_plots()                               # print all names
show_plot("rolling_signal"; seconds = 0.1)
show_plot("star_catalogue"; size = 10)
```

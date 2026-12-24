# Animated documents

This plan keeps three kinds of statement apart:

- **Intent**: what the author of these programs wants. Only the author changes it.
- **Today**: what the code and the prototypes do now, with the file that shows it.
- **Proposal**: how the pieces could fit, as inferred while writing this plan. What the author has
  decided says so.

## Intent

**What it is for.** Explanations in the browser: articles like Bartosz Ciechanowski's, a fully
animated talk on a scientific paper, and explanations like a full 3Blue1Brown video, without learning
Manim and without recording a video. The browser is the one place that can host an article, a talk
and a web page, and anything between them; whether a document has pages matters least. Typst gives
the typography, layout, and styling. The documents are interactive, but above all they play over time.

**The gap it fills.** JavaScript slide frameworks such as Reveal, static document generators, and
animated data each cover a part; Tanim joins them.

**Figures in a talk.** Once the machinery exists, a talk names figure 1, then figure 2, with a light
description of what changes between them, mostly about styling, and the change animates by itself,
like Morph in PowerPoint.

**No hand-made glue.** Figures are not only made in Tanim: figures of data come from Julia. The author
does not connect Tanim to Grafico or WgpuMakie by hand.

**3D belongs in documents too.** A Tanim document without 3D animation would not be ideal.

**Clean programs.** Each program can be described in one sentence that mentions no other:

- **Tanim**, a Typst package for writing documents that move. Being Typst, it is also a language for
  authoring and drawing figures and content, not only for placing them.
- **Grafico**: turns data into figures.
- **WgpuMakie**: draws Makie figures, on screen or into files.

The setup stays clean as long as:

1. each thing has one owner;
2. no program knows another, and they meet only through a public format that any other program
   could also write or read;
3. each works alone: a saved figure plays in any browser, and Tanim takes figures from any program;
4. the format where they meet holds few ideas, and they rarely change.

**Saved figures** work without Julia, and Grafico and WgpuMakie keep their own tests, each in its
own repository.

## Today

**The Tanim prototype's model** is in `tanim-claude/docs/model.md`. It records the choices of that
prototype, not the intent above. A document is a set of *cels*, named things
with geometry, such as a heading, a term inside an equation or a circle in a drawing. *Named
values*, numbers such as the `playhead` that moves from slide to slide, a slider, or `time`, decide
which cels exist and where. When a value changes, Tanim compares the cels before and after and
animates the difference: a cel with the same name on both sides moves or changes its paint, a new
cel enters, and a missing one exits. Geometry is carried from place to place, never averaged. A
`canvas`, such as a WebGL scene, is one opaque cel that crossfades.

**A talk with figures that grow from one another already runs** with the prototypes, in
`tanim-claude/examples/figure-states.typ`. The Julia script describes each state as a plot and saves
them together; CairoMakie draws them:

```julia
using Grafico, CairoMakie

rows = [(x = Float64(i), y = 0.8i + 0.6sin(i), parity = isodd(i) ? "odd" : "even") for i in 1:16]
line(x; a = 1.0, b = 0.0) = a .* x .+ b

points = @plot data(rows) * mapping(:x => "Time (s)", :y => "Reading (V)") begin
    visual(Scatter)
end
fitted = @plot data(rows) * mapping(:x => "Time (s)", :y => "Reading (V)") begin
    visual(Scatter)
    f = fit(line, (a = 1.0, b = 0.0))
    f * visual(Lines)
end
colored = Grafico.set_mapping(fitted, 1, :color, :parity)

save("readings.svg", :points => points, :fitted => fitted, :colored => colored)
```

Each part of the figure is a group with a name: a line takes the name of its line in the plot, such
as `f`, and the parts of an axis take Makie's names, such as `x axis/ticklabels`. The talk names a
state on each slide:

```typst
#let readings = states(read("readings.svg"), name: "readings")

#slide[
  = Sixteen readings
  #readings("points")
]
#slide[
  = A straight line through them
  $ F(t) = a t + b $
  #readings("fitted")
]
#slide[
  = Odd and even readings
  #readings("colored")
]
```

From the first slide to the second, the dots stay, the line `f` enters, and the equation enters with
the new heading. From the second to the third, the dots keep their places and change color.

**WgpuMakie's web viewer** draws figures and the moments between them. `WgpuMakie.describe(figure)` gives the *description*
of a figure, the bytes from which the viewer draws it without Julia. A page reads two of them and shows any
moment between the figures:

```js
import { openFigure } from './core.js'

const figure = await openFigure(canvas)
figure.read(points, 1)
figure.read(fitted, 2)
figure.move(1, 2, 0.5)   // halfway from the points to the fit
figure.draw(devicePixelRatio)
```

Each part of a figure has a name, such as `axis 1/x axis/ticklabels`, and parts with the same name in both figures are the
same thing. They move and change their colors, ticks stay at their values while the axis changes its limits, a text
that changes melts and becomes solid again, a new text is written, and all other new parts fade in.

## Proposal

Inferred while writing this plan from the intent, except where it says who decided. The prototypes are a reference,
and may be replaced.

```text
┌──────────────────────┐   ┌──────────────────────┐
│ Julia: Grafico plots │   │ Typst: the document  │
│ points, fitted       │   │ readings("fitted")   │
└──────────┬───────────┘   └──────────┬───────────┘
           │ WgpuMakie saves          │ Tanim compiles
           ▼                          ▼
┌──────────────────────┐   ┌──────────────────────┐
│ figure file          │   │ page: headings, text,│
│ "points", "fitted"   │   │ an empty canvas      │
└──────────┬───────────┘   └──────────┬───────────┘
           └────────────┬─────────────┘
                        ▼
       ┌─────────────────────────────────┐
       │ browser: on each frame, Tanim   │
       │ asks the web viewer for the     │
       │ moment between two states       │
       └─────────────────────────────────┘
```

- **The meeting point is a figure file with named states and named parts.** The file holds the description of the figure for
  each state that the author names, and for sampled values of a slider or of `time`. States share the arrays that
  are equal in them, so a figure whose colors change is saved with its data once.
- **The web viewer draws every figure, in 2D and in 3D.** The author decided this, so no figure is an SVG. Tanim loads
  the viewer next to the figure files, once for each page. The page needs WebGPU, and shows a saved picture of the figure
  until the viewer is ready.
- **Tanim keeps the time, and the viewer draws a moment.** The document says which two states a figure is between and how
  far it has come. A transition can therefore run forward and backward, stop at any point, and follow a scroll bar.
- **A document asks a figure three things**: show this moment, name your parts, and give the outline of a part as the reader sees
  it. The last one lets Typst text morph into a part of a figure, also of a 3D scene: it lands on the part where the
  camera shows it at that moment.
- **Grafico names the parts, and chooses how one becomes another.** The author decided this. Only Julia knows which mark shows which
  data. When a transition needs that, such as dots that fly from a scatter plot into the bars of a histogram,
  Grafico writes it into the description. For parts that can't be mixed, the description also says whether they fade,
  shrink, melt or are written.
- **A slider joins Typst and Julia by its name**: a value `k` in Julia and a slider `k` in Typst are the same value, the way
  two parts with the same name are the same object.
- TODO: a public way to write an animation or a transition of WgpuMakie. Today, the functions that let the graphics card run a
  function of Julia on the arrays of a plot are internal, for an animation without end (`src/animations.jl`) and for the way
  between two figures (`src/transitions.jl`). The transitions that WgpuMakie brings, such as mixing, fading and melting, are
  shaders too, so all of them should be written in one way.
- TODO: the light description of a transition (how a new part enters, how long it takes) belongs to Tanim, written in
  Typst next to the slide. To settle: which of the two wins if Grafico chose another way for the same part.
- TODO: printing a document, and reading it in a browser without WebGPU. The saved picture could serve both.

## Examples to write out

WIP. Each one as the code its author writes, in Typst and in Julia.

- **An article like Ciechanowski's**: the reader scrolls, figures change with the text and with
  sliders, and several figures are in 3D and turn under the mouse.
- **An explanation like a 3Blue1Brown video**: one long sequence over time; equations rearrange,
  terms fly into a plot, the plot grows a new curve, the camera moves.

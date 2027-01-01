# README trefoil animation

[The opening figures](intro.jl) plot the three coordinates of a trefoil against time. A Julia element shader moves the same 6,048 scatter markers into the x–z projection. WgpuMakie handles the axes and LaTeX labels with its default transitions.

[The renderer](render.jl) computes the camera projection, depth order and colors of 24 strands in Julia. The strands separate into individual knots, spiral outward and trace [the lettering](lettering.jl). WgpuMakie draws each scene offscreen. [The timeline](timeline.jl) sets the camera speed and replays every fifth moving frame in reverse, skipping the reading pauses.

## Regenerate both GIFs

Run these commands from the repository root with a working WgpuMakie desktop GPU backend and FFmpeg on the path. Allow about 10 GB of temporary space for the raw frames.

```sh
julia --project=examples -e 'using Pkg; Pkg.instantiate()'
export TREFOIL_FRAMES="$(mktemp -d)"
julia --project=examples --threads=auto docs/trefoil/render.jl
julia --startup-file=no docs/trefoil/verify.jl
sh docs/trefoil/encode.sh
```

The verifier checks for unintended pauses during the camera motion and compares each rewind frame with its forward counterpart. The encoder writes the 760 × 320 GIFs at 25 fps to [docs/pictures](../pictures). You can delete the two raw files in `TREFOIL_FRAMES` after encoding.

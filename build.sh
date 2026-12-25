#!/bin/sh
# Build the website: sh website/build.sh
#
#     src/viewer ──▶ gen/core/build.jl ──▶ the web viewer ───────┐
#                                      └─▶ the viewer for files ─┴─▶ website/scripts/*.jl ──▶ website/figures
#
# To see the page, serve the folder, for example with `python3 -m http.server -d website`. A computer without a graphics card needs a Vulkan driver
# for the processor, such as the package mesa-vulkan-drivers of Ubuntu, and shows small figures at a better speed:
#
#     STARS=8000 POINTS=200000 MARKERS=20000 sh website/build.sh
#
# While you work on one section, run only its script again, and then `write-sizes.mjs`.
set -e
cd "$(dirname "$0")/.."
julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
julia --project=gen/core gen/core/build.jl web
julia --project=gen/core gen/core/build.jl library
julia --project=website/scripts -e 'using Pkg; Pkg.instantiate()'
rm -rf website/figures
for figures in stars line measurements-to-heatmap heatmap-to-blob plots-2d plots-3d makie-logo demos presentation/make; do
    julia --project=website/scripts "website/scripts/$figures.jl"
done
node website/scripts/write-sizes.mjs

#!/bin/sh
# Build the website: sh website/build.sh
#
#     src/viewer ──▶ gen/core/build.jl ──▶ the web viewer ───────┐
#                                      └─▶ the viewer for files ─┴─▶ website/scripts/*.jl, website/demos/*/figures.jl ──▶ website/figures
#
# It makes only the figures whose code has changed since the last build: those of the home page, or those of one demo. `scripts/parts.jl` finds them.
# `rm -r website/figures` makes the next build start from nothing.
#
# To see the page, serve the folder, for example with `python3 -m http.server -d website`. A computer without a graphics card needs a Vulkan driver
# for the processor, such as the package mesa-vulkan-drivers of Ubuntu, and shows small figures at a better speed:
#
#     STARS=8000 POINTS=200000 MARKERS=20000 sh website/build.sh
#
# To add a demo, make a folder in `demos` with these files, and the gallery shows it:
#
#     index.html    the webpage of the demo
#     demo.json     its title and its place in the gallery
#     figures.jl    saves its figures in `figures/<name of the folder>`
#     card.webp     the picture of its card in the gallery
#     card.js       if the card draws the figure `card.html`: how it moves. `gallery-cards.js` says what is in it
#     card.mp4      if the card plays a recording. Safari and Firefox need `card.webm` too
set -e
cd "$(dirname "$0")/.."
parts=$(julia website/scripts/parts.jl)
echo "To build: ${parts:-nothing}"
case "$parts" in viewer*)
  julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'
  julia --project=gen/core gen/core/build.jl web
  julia --project=gen/core gen/core/build.jl library
  julia -e 'include("website/scripts/parts.jl"); mark_built("viewer")'
  parts=${parts#viewer}
esac
if [ -n "$parts" ]; then
  julia --project=website/scripts -e 'using Pkg; Pkg.instantiate()'
  # shellcheck disable=SC2086 # Each word is a part.
  julia --project=website/scripts website/scripts/figures.jl $parts
fi
node website/scripts/write-lists.mjs

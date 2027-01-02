#!/bin/sh
# Build the website: sh build.sh
#
# Uses the WgpuMakie checkout at $WGPUMakie_DIR (default: sibling ../wgpumakie).
#
#     $PKG/src/viewer ──▶ $PKG/gen/core/build.jl ──▶ the web viewer ───────┐
#                                                 └─▶ the viewer for files ─┴─▶ scripts/*.jl, demos/*/figures.jl ──▶ figures
#
# It makes only the figures whose code has changed since the last build: those of the home page, of the page `pipeline`, or of one demo. `scripts/parts.jl` finds them.
# `rm -r figures` makes the next build start from nothing.
#
# To see the page, serve the folder, for example with `python3 -m http.server`. A computer without a graphics card needs a Vulkan driver
# for the processor, such as the package mesa-vulkan-drivers of Ubuntu, and shows small figures at a better speed:
#
#     STARS=8000 POINTS=200000 MARKERS=20000 sh build.sh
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
WEBSITE="$(cd "$(dirname "$0")" && pwd)"
PKG="${WGPUMakie_DIR:-$(dirname "$WEBSITE")/wgpumakie}"
if [ ! -f "$PKG/Project.toml" ]; then
  echo "WgpuMakie checkout not found at $PKG (set WGPUMakie_DIR or check out WgpuMakie beside this folder)." >&2
  exit 1
fi
export WGPUMakie_DIR="$PKG"
parts=$(julia "$WEBSITE/scripts/parts.jl")
echo "To build: ${parts:-nothing}"
case "$parts" in viewer*)
  julia --project="$PKG/gen/core" -e 'using Pkg; Pkg.instantiate()'
  julia --project="$PKG/gen/core" "$PKG/gen/core/build.jl" web
  julia --project="$PKG/gen/core" "$PKG/gen/core/build.jl" library
  julia -e "include(\"$WEBSITE/scripts/parts.jl\"); mark_built(\"viewer\")"
  parts=${parts#viewer}
esac
if [ -n "$parts" ]; then
  julia --project="$WEBSITE/scripts" -e 'using Pkg; Pkg.instantiate()'
  # shellcheck disable=SC2086 # Each word is a part.
  julia --project="$WEBSITE/scripts" "$WEBSITE/scripts/figures.jl" $parts
fi
node "$WEBSITE/pipeline/check.mjs"
node "$WEBSITE/scripts/write-lists.mjs"

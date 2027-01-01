#!/bin/sh
set -eu
output="$(dirname "$0")/../pictures"
for theme in dark light; do
    src="$TREFOIL_FRAMES/rewind-$theme.raw"
    test "$(wc -c < "$src")" -eq 4646092800
    ffmpeg -y -v error -f rawvideo -pixel_format rgba -s 1520x640 -framerate 50 -i "$src" \
      -filter_complex "[0:v]select='not(mod(n,2))',setpts=N/(25*TB),format=rgb24,scale=760:320:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=none" \
      -r 25 -loop 0 "$output/hero-morph-$theme.gif"
done

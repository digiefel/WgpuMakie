#!/bin/sh
# The brightness of each frame of the wind tunnel, for each marker: sh flashes.sh <measuring app>. Serve <sites>/m184 on 8303 and <sites>/smooth on 8304 before.
here=$(cd "$(dirname "$0")" && pwd)
for file in rect-1M rect-4M fast-4M circle-1M circle-4M; do echo "== 184, $file"; "$1" "http://127.0.0.1:8303/demos/wind-tunnel/?count=1M&file=$file" "$here/flashes.js" fast 90 | grep "PART\|ERROR\|END"; done
for file in rect-1M rect-4M; do echo "== smooth, $file"; "$1" "http://127.0.0.1:8304/demos/wind-tunnel/?count=1M&file=$file" "$here/flashes.js" fast 90 | grep "PART\|ERROR\|END"; done
echo "== 184, rect-1M, with Safari's limit of 60 FPS"; "$1" "http://127.0.0.1:8303/demos/wind-tunnel/?count=1M&file=rect-1M" "$here/flashes.js" safari 90 | grep "PART\|ERROR\|END"

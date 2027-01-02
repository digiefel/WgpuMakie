#!/bin/sh
# The wind tunnel with other markers, drawn by #184 and by the trial that smooths 2D markers while they are drawn (ee68e43). First: sh prepare.sh <sites>.
#   sh markers.sh <sites> <measuring app>      Serve <sites>/m184 on 8303 and <sites>/smooth on 8304 before.
set -e
here=$(cd "$(dirname "$0")" && pwd)
for n in m184:markers-184 smooth:markers-smooth; do [ -d "$1/${n%:*}" ] || { cp -R "$1/new" "$1/${n%:*}"; rm -r "$1/${n%:*}/figures/wind-tunnel"; tar xzf "$here/${n#*:}.tgz" -C "$1/${n%:*}"; }; done
[ -n "$2" ] || exit 0
for round in 1 2; do for file in rect-4M circle-4M fast-4M rect-1M circle-1M; do for v in 184:8303 smooth:8304; do
  [ "$file ${v%:*}" = "fast-4M smooth" ] && continue
  echo "== round $round, $file, ${v%:*}"
  "$2" "http://127.0.0.1:${v#*:}/demos/wind-tunnel/?count=1M&quick&file=$file" "$here/tunnel.js" fast 60 | grep "everything\|without drawing\|ERROR\|END"
done; done; done

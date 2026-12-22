#!/bin/sh
# Download WgpuMakie's web viewer into website/viewer. The page needs it to draw its live figure.
#
#     wgpu-makie-web.tar.gz of a release ──▶ viewer/wgpu_makie_web.js, viewer/viewer.wasm.gz
#
# The recordings in figs/*.bin hold the messages that Julia sent to a viewer of this version. If you change the
# version, record them again.
set -e
version=v0.3.1
sha256=b571c68bb87bfd976cdd733e97019bf177b149e25cd996f10e4f39110c8aafdf

cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
curl --fail --silent --show-error --location --output "$work/viewer.tar.gz" \
  "https://github.com/digiefel/WgpuMakie/releases/download/$version/wgpu-makie-web.tar.gz"
echo "$sha256  $work/viewer.tar.gz" | shasum --algorithm 256 --check --status || { echo "The downloaded viewer is not the one of $version." >&2; exit 1; }
tar -xzf "$work/viewer.tar.gz" -C "$work"

mkdir -p viewer
cp "$work/module/wgpu_makie_web.js" viewer/
gzip -9 -c "$work/module/wgpu_makie_web_bg.wasm" > viewer/viewer.wasm.gz # 5 MB becomes 2 MB; figure.js unpacks it

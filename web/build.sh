#!/bin/sh
# Build the WebAssembly viewer as a folder that a web page can load: viewer.js, pixels.js, and in
# module/ the JavaScript module and the WebAssembly file that viewer.js loads.
#
#     sh web/build.sh [OUT]
#
# OUT is web/ by default, so viewer.js finds its module beside it. With another OUT, the script copies
# viewer.js and pixels.js there, so a program that ships the viewer gets it whole, also from an
# installed copy of the package whose files it cannot write. Cargo puts its build in
# $CARGO_TARGET_DIR, or crates/target. The build leaves out the names of functions, which only
# debuggers use.
#
# Needs the wasm32-unknown-unknown Rust target and wasm-bindgen-cli at the version in Cargo.lock.
set -eu
WEB="$(cd "$(dirname "$0")" && pwd)"
CRATES="$(cd "$WEB/../crates" && pwd)"
OUT="${1:-$WEB}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
TARGET="${CARGO_TARGET_DIR:-$CRATES/target}"
cargo build --locked --manifest-path "$CRATES/Cargo.toml" --target-dir "$TARGET" \
  --profile web --target wasm32-unknown-unknown -p wgpu-makie-web
wasm-bindgen --target web --remove-name-section --remove-producers-section --out-dir "$OUT/module" \
  "$TARGET/wasm32-unknown-unknown/web/wgpu_makie_web.wasm"
if [ "$OUT" != "$WEB" ]; then
  cp "$WEB/viewer.js" "$WEB/pixels.js" "$OUT/"
fi

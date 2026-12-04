#!/bin/sh
# Build the WebAssembly viewer in crates/target/web-module, as the JavaScript module that viewer.js
# loads. The build leaves out the names of functions, which only debuggers use.
#
# Needs the wasm32-unknown-unknown Rust target and wasm-bindgen-cli at the version in Cargo.lock.
set -eu
CRATES="$(cd "$(dirname "$0")/../crates" && pwd)"
cd "$CRATES"
cargo build --profile web --target wasm32-unknown-unknown -p wgpu-makie-web
wasm-bindgen --target web --remove-name-section --remove-producers-section --out-dir target/web-module \
  target/wasm32-unknown-unknown/web/wgpu_makie_web.wasm

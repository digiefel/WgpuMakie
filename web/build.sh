#!/bin/sh
# Build the WebAssembly viewer twice: in crates/target/web for pages that load it with a plain
# <script>, such as the figures that Grafico saves (`WgpuMakie.find_web_viewer` looks there), and
# in crates/target/web-module as the JavaScript module that viewer.js loads.
#
# Needs the wasm32-unknown-unknown Rust target and wasm-bindgen-cli at the version in Cargo.lock.
set -eu
CRATES="$(cd "$(dirname "$0")/../crates" && pwd)"
cd "$CRATES"
cargo build --release --target wasm32-unknown-unknown -p wgpu-makie-web
wasm-bindgen --target no-modules --no-typescript --out-dir target/web \
  target/wasm32-unknown-unknown/release/wgpu_makie_web.wasm
wasm-bindgen --target web --out-dir target/web-module \
  target/wasm32-unknown-unknown/release/wgpu_makie_web.wasm

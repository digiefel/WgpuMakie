#!/bin/sh
# Build the WebAssembly viewer for pages that load it with a plain <script>, such as the figures that
# Grafico saves. The output goes to crates/target/web, where `WgpuMakie.find_web_viewer` looks.
#
# Needs the wasm32-unknown-unknown Rust target and wasm-bindgen-cli at the version in Cargo.lock.
set -eu
CRATES="$(cd "$(dirname "$0")/../crates" && pwd)"
cd "$CRATES"
cargo build --release --target wasm32-unknown-unknown -p wgpu-makie-web
wasm-bindgen --target no-modules --no-typescript --out-dir target/web \
  target/wasm32-unknown-unknown/release/wgpu_makie_web.wasm

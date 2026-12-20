# The viewers of WgpuMakie, written in Rust: the program `wgpu-makie-viewer`, which draws a figure in
# a window of its own or into an image file, and the web viewer, which draws it in a web page. Pkg
# installs both as artifacts, which the workflow `build` of the repository builds for each version:
#
#     version in Project.toml ── GitHub Actions ──▶ release v<version> ──▶ Artifacts.toml ──▶ Pkg
#
# To use viewers built from this repository, point the artifacts at the folders of that build in the
# `Overrides.toml` of a Julia depot, as for any artifact: `wgpu_makie_viewer` at
# `crates/target/release` after `cargo build --release`, and `wgpu_makie_web` at `web` after
# `sh web/build.sh`.

"""
    viewer_program() -> String

The path of the native viewer `wgpu-makie-viewer`.
"""
viewer_program() = joinpath(artifact"wgpu_makie_viewer", "wgpu-makie-viewer")

"""
    web_viewer_folder() -> String

The folder of the web viewer: `viewer.js`, which a web page imports to draw figures, `pixels.js`,
and in `module` the WebAssembly module that `viewer.js` loads.
"""
web_viewer_folder() = artifact"wgpu_makie_web"

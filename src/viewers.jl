# The viewers of WgpuMakie, written in Rust: the library `wgpu_makie_viewer`, which Julia loads to
# draw a figure in a window or into an image file, and the web viewer, which draws it in a web page.
# Pkg installs both as artifacts, which the workflow `build` of the repository builds for each
# version:
#
#     version in Project.toml ── GitHub Actions ──▶ release v<version> ──▶ Artifacts.toml ──▶ Pkg
#
# To use viewers built from this repository, point the artifacts at the folders of that build in the
# `Overrides.toml` of a Julia depot, as for any artifact: `wgpu_makie_viewer` at
# `crates/target/release` after `cargo build --release -p wgpu-makie-library`, and `wgpu_makie_web`
# at `web` after `sh web/build.sh`.

"""
    viewer_library_path() -> String

The path of the native viewer, the library `wgpu_makie_viewer` that Julia loads to draw figures in
windows of its own process and offscreen.
"""
function viewer_library_path()
    return joinpath(_viewer_folder(), "$(Sys.iswindows() ? "" : "lib")wgpu_makie_viewer.$(Libdl.dlext)")
end

# The folder of the artifact `wgpu_makie_viewer`, as `artifact"wgpu_makie_viewer"` gives it, with an
# override in `Overrides.toml` first. Looked up when called, so that WgpuMakie also loads, and can
# use a viewer built from this repository, on a platform that the release has no viewer for.
function _viewer_folder()
    override = Artifacts.query_override(Base.PkgId(@__MODULE__).uuid, "wgpu_makie_viewer")
    isnothing(override) || return override
    hash = Artifacts.artifact_hash("wgpu_makie_viewer", joinpath(pkgdir(@__MODULE__), "Artifacts.toml"))
    isnothing(hash) && error("WgpuMakie has no prebuilt viewer for this platform. Build it with `cargo build --release -p wgpu-makie-library` in $(joinpath(pkgdir(@__MODULE__), "crates")), and point the artifact `wgpu_makie_viewer` at `crates/target/release` in `Overrides.toml`.")
    return Artifacts.artifact_path(hash)
end

"""
    web_viewer_folder() -> String

The folder of the web viewer: `viewer.js`, which a web page imports to draw figures, `pixels.js`,
and in `module` the WebAssembly module that `viewer.js` loads.
"""
web_viewer_folder() = artifact"wgpu_makie_web"

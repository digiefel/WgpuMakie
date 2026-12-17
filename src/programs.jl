# The programs of WgpuMakie, written in Rust: the native viewer `wgpu-makie-viewer`, which draws a
# figure in a window of its own or into an image file, and the web viewer, which draws it in a web
# page. Pkg installs both as artifacts, built by the workflow `programs` of the repository from the
# same commit as this code:
#
#     crates/ ── GitHub Actions ──▶ release programs-<commit> ──▶ Artifacts.toml ──▶ Pkg
#
# With the setting `local_build`, WgpuMakie uses the programs built in its own folder instead, for
# work on the Rust code: `cargo build --release` in `crates`, and `sh web/build.sh`.

const LOCAL_BUILD = @load_preference("local_build", false)

"""
    use_local_build!(on::Bool = true)

Make WgpuMakie use the programs built in its own folder, `crates/target/release/wgpu-makie-viewer`
and the web viewer in `web`, instead of the ones that Pkg installed. Takes effect when Julia starts
again. The setting lives in the `LocalPreferences.toml` of the active environment.
"""
function use_local_build!(on::Bool = true)
    @set_preferences!("local_build" => on)
    @info "WgpuMakie uses the $(on ? "programs built in $(pkgdir(@__MODULE__))" : "programs installed by Pkg") after Julia starts again."
end

"""
    viewer_program() -> String

The path of the native viewer `wgpu-makie-viewer`.
"""
function viewer_program()
    if LOCAL_BUILD
        path = joinpath(pkgdir(@__MODULE__), "crates", "target", "release", "wgpu-makie-viewer")
        isfile(path) || error("The local build of the viewer is missing. Build it with `cargo build --release` in $(dirname(dirname(dirname(path)))).")
        return path
    end
    return joinpath(artifact"wgpu_makie_viewer", "wgpu-makie-viewer")
end

"""
    web_viewer_folder() -> String

The folder of the web viewer: `viewer.js`, which a web page imports to draw figures, `pixels.js`,
and in `module` the WebAssembly module that `viewer.js` loads.
"""
function web_viewer_folder()
    if LOCAL_BUILD
        folder = joinpath(pkgdir(@__MODULE__), "web")
        isdir(joinpath(folder, "module")) || error("The local build of the web viewer is missing. Build it with `sh web/build.sh` in $(pkgdir(@__MODULE__)).")
        return folder
    end
    return artifact"wgpu_makie_web"
end

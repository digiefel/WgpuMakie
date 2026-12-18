# The viewers of WgpuMakie, written in Rust: the library `wgpu_makie_viewer`, which Julia loads to
# draw a figure in a window or into an image file, and the web viewer, which draws it in a web page. Pkg
# installs both as artifacts, which the workflow `build` of the repository builds for each version:
#
#     version in Project.toml ── GitHub Actions ──▶ release v<version> ──▶ Artifacts.toml ──▶ Pkg
#
# With the setting `local_build`, WgpuMakie uses the viewers built in its own folder instead, for
# work on the Rust code: `cargo build --release` in `crates`, and `sh web/build.sh`.

const LOCAL_BUILD = @load_preference("local_build", false)

"""
    use_local_build!(on::Bool = true)

Make WgpuMakie use the viewers built in its own folder, `crates/target/release/wgpu-makie-viewer`
and the web viewer in `web`, instead of the ones that Pkg installed. Takes effect when Julia starts
again. The setting lives in the `LocalPreferences.toml` of the active environment.
"""
function use_local_build!(on::Bool = true)
    @set_preferences!("local_build" => on)
    @info "WgpuMakie uses the $(on ? "viewers built in $(pkgdir(@__MODULE__))" : "viewers installed by Pkg") after Julia starts again."
end

"""
    viewer_library_path() -> String

The path of the native viewer, the library `wgpu_makie_viewer` that Julia loads to draw figures in
windows of its own process and offscreen.
"""
function viewer_library_path()
    name = "$(Sys.iswindows() ? "" : "lib")wgpu_makie_viewer.$(Libdl.dlext)"
    if LOCAL_BUILD
        path = joinpath(pkgdir(@__MODULE__), "crates", "target", "release", name)
        isfile(path) || error("The local build of the viewer is missing. Build it with `cargo build --release` in $(dirname(dirname(dirname(path)))).")
        return path
    end
    return joinpath(artifact"wgpu_makie_viewer", name)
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

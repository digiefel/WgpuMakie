# The viewers of WgpuMakie. One is written in Julia and draws unless a program asks for `viewer = :rust`, which is the other. Each has a
# library, which Julia loads to draw a figure in a window or into an image file, and a part that draws in a web page. Each of these four comes from the first of two places that has it:
#
#     viewer            built in this folder (developers)             released build (users)
#     ───────────────   ───────────────────────────────────────────   ──────────────────────────────
#     Rust, native      crates/target/release, after                  artifact `wgpu_makie_viewer`
#                       `cargo build --release -p wgpu-makie-library`
#     Rust, web         web/module, after `sh web/build.sh`           artifact `wgpu_makie_web`
#     Julia, native     native, after `julia --project=gen/core       artifact `wgpu_makie_desktop`
#                       gen/core/build.jl library`
#     Julia, web        web/core.wasm, after `julia                   artifact `wgpu_makie_web`
#                       --project=gen/core gen/core/build.jl web`
#
# A copy that Pkg installs never holds a build, so users always get the released one. The workflow
# `build` of the repository builds the released viewers for each version:
#
#     version in Project.toml ── GitHub Actions ──▶ release v<version> ──▶ Artifacts.toml ──▶ Pkg
#
# If this folder holds code that differs from its last build, or from the release when it holds no build, WgpuMakie still loads that
# older build without a warning. Rebuild after each change to the Rust code, and to the Julia code in `src/viewer` or `src/host`.

"""
    viewer_library_path() -> String

The path of the native viewer, the library `wgpu_makie_viewer` that Julia loads to draw figures in
windows of its own process and offscreen.
"""
function viewer_library_path()
    name = "$(Sys.iswindows() ? "" : "lib")wgpu_makie_viewer.$(Libdl.dlext)"
    built = joinpath(pkgdir(@__MODULE__), "crates", "target", "release", name)
    isfile(built) && return built
    return joinpath(_released_viewer_folder(), name)
end

# The folder of the artifact `wgpu_makie_viewer`. Looked up when called, so that WgpuMakie also
# loads, and can use a viewer built in this folder, on a platform that the release has no viewer for.
function _released_viewer_folder()
    hash = Artifacts.artifact_hash("wgpu_makie_viewer", joinpath(pkgdir(@__MODULE__), "Artifacts.toml"))
    isnothing(hash) && error("WgpuMakie has no prebuilt viewer for this platform. Build it with `cargo build --release -p wgpu-makie-library` in $(joinpath(pkgdir(@__MODULE__), "crates")).")
    return Artifacts.artifact_path(hash)
end

"""
    desktop_viewer_path() -> String

The path of the library of the viewer written in Julia, which draws figures in windows and into pictures.
"""
function desktop_viewer_path()
    name = "wgpu_makie_desktop.$(Libdl.dlext)"
    built = joinpath(pkgdir(@__MODULE__), "native", name)
    isfile(built) && return built
    hash = Artifacts.artifact_hash("wgpu_makie_desktop", joinpath(pkgdir(@__MODULE__), "Artifacts.toml"))
    isnothing(hash) && error("WgpuMakie has no prebuilt library of the Julia viewer for this platform. Build it with `julia --project=gen/core gen/core/build.jl library` in $(pkgdir(@__MODULE__)).")
    return joinpath(Artifacts.artifact_path(hash), name)
end

"""
    web_viewer_folder(; viewer = :julia) -> String

The folder of the web viewer. A web page imports `page.js` from it to draw figures with the viewer in Julia, which
loads `core.wasm`. With `viewer = :rust`, it imports `viewer.js`, which loads the WebAssembly module in `module`.
"""
function web_viewer_folder(; viewer::Symbol = :julia)
    built = joinpath(pkgdir(@__MODULE__), "web")
    ispath(joinpath(built, viewer === :julia ? "core.wasm" : "module")) && return built
    return artifact"wgpu_makie_web"
end

# The *viewer* is the part of WgpuMakie that draws. It is a library, which Julia loads to draw a figure in a window or into an image
# file, and a part that draws in a web page. Each of these two comes from the first of two places that has it:
#
#     viewer         built in this folder (developers)               released build (users)
#     ────────────   ─────────────────────────────────────────────   ─────────────────────────────
#     library        native, after `julia --project=gen/core         artifact `wgpu_makie_desktop`
#                    gen/core/build.jl library`
#     in web pages   web/*.wasm, after `julia --project=gen/core     artifact `wgpu_makie_web`
#                    gen/core/build.jl web`
#
# A copy that Pkg installs never holds a build, so users always get the released one. The workflow
# `build` of the repository builds the released viewer for each version:
#
#     version in Project.toml ── GitHub Actions ──▶ release v<version> ──▶ Artifacts.toml ──▶ Pkg
#
# If this folder holds code that differs from its last build, or from the release when it holds no build, WgpuMakie still loads that
# older build without a warning. Rebuild after each change in `src/viewer` or `src/host`.

"""
    desktop_viewer_path() -> String

The path of the library that draws figures in windows and into pictures.
"""
function desktop_viewer_path()
    name = "wgpu_makie_desktop.$(Libdl.dlext)"
    built = joinpath(pkgdir(@__MODULE__), "native", name)
    isfile(built) && return built
    hash = Artifacts.artifact_hash("wgpu_makie_desktop", joinpath(pkgdir(@__MODULE__), "Artifacts.toml"))
    isnothing(hash) && error("WgpuMakie has no prebuilt viewer for this platform. Build it with `julia --project=gen/core gen/core/build.jl library` in $(pkgdir(@__MODULE__)).")
    return joinpath(Artifacts.artifact_path(hash), name)
end

"""
    web_viewer_folder() -> String

The folder of the web viewer. A web page imports `page.js` from it to draw figures, which loads `core.wasm`.
"""
function web_viewer_folder()
    built = joinpath(pkgdir(@__MODULE__), "web")
    ispath(joinpath(built, "core.wasm")) && return built
    return artifact"wgpu_makie_web"
end

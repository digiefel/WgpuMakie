# Write Artifacts.toml for the files of a release of the viewers:
#
#     julia .github/artifacts.jl FOLDER URL
#
# FOLDER holds the files `wgpu-makie-viewer-<platform>.tar.gz`, `wgpu-makie-desktop-<platform>.tar.gz` and `wgpu-makie-web.tar.gz`, and URL
# is the address of the release, where Pkg downloads them. Each artifact gets the hash of its files,
# by which Pkg finds an installed copy, and the SHA-256 of its file, which Pkg checks after a download.
using Artifacts, Base.BinaryPlatforms, SHA, TOML, Tar

folder, url = ARGS

# The hash of the files inside a tarball, computed as git computes the hash of a folder.
tree_hash(file) = Tar.tree_hash(IOBuffer(read(`gzip -dc $file`)))
sha256_of(file) = bytes2hex(open(sha256, file))

function entry(file; platform = nothing)
    e = Dict{String,Any}(
        "git-tree-sha1" => tree_hash(joinpath(folder, file)),
        "download" => [Dict("url" => "$url/$file", "sha256" => sha256_of(joinpath(folder, file)))],
    )
    platform === nothing || merge!(e, Dict(k => v for (k, v) in tags(platform) if k != "julia_version"))
    return e
end

# The platforms that the workflow builds the libraries for, by the name of its file.
const PLATFORMS = Dict(
    "aarch64-apple-darwin" => Platform("aarch64", "macos"),
    "x86_64-linux-gnu" => Platform("x86_64", "linux"; libc = "glibc"),
    "x86_64-w64-mingw32" => Platform("x86_64", "windows"),
)

for_each_platform(library) = [entry("wgpu-makie-$library-$name.tar.gz"; platform) for (name, platform) in sort!(collect(PLATFORMS); by = first)]
artifacts = Dict{String,Any}(
    "wgpu_makie_viewer" => for_each_platform("viewer"),
    "wgpu_makie_desktop" => for_each_platform("desktop"),
    "wgpu_makie_web" => entry("wgpu-makie-web.tar.gz"),
)
open(io -> TOML.print(io, artifacts; sorted = true), joinpath(dirname(@__DIR__), "Artifacts.toml"), "w")

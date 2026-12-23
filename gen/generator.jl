# Generate src/desktop/C.jl, the Julia functions and types of wgpu's C library, from its headers:
#
#     julia --project=gen gen/generator.jl
#
# Run it again when `wgpu_native_jll` gets a new version.
using Clang.Generators
using wgpu_native_jll

headers = joinpath.(wgpu_native_jll.artifact_dir, "include", "webgpu", ["webgpu.h", "wgpu.h"])
options = load_options(joinpath(@__DIR__, "generator.toml"))
arguments = [get_default_args(); "-I$(dirname(first(headers)))"]
cd(() -> build!(create_context(headers, arguments, options)), @__DIR__)

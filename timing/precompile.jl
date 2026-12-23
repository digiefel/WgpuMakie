# How long Julia compiles WgpuMakie after an install, with all of its warm-up code, without that of the Julia viewer, and without that of
# the Rust viewer. Everything that WgpuMakie depends on is compiled before. The difference is what each viewer costs.
#     julia precompile.jl <folder of WgpuMakie>
using Pkg
source = abspath(ARGS[1])
function cut(text, first, last)
    a = findfirst(first, text)[1]
    b = findnext(last, text, a)[1]
    return text[1:(a - 1)] * text[b:end]
end
versions = [
    "all" => identity,
    "without the Julia viewer" => t -> cut(t, "        ## The Julia viewer, as far", "    end\nend\n# What needs"),
    "without the Rust viewer" => t -> cut(t, "        scr = Screen(nothing", "        ## The Julia viewer, as far"),
]
for (name, change) in versions[isempty(ARGS[2:end]) ? (1:3) : parse.(Int, ARGS[2:end])]
    copy = joinpath(mktempdir(), "WgpuMakie"); mkpath(copy)
    for part in ("Project.toml", "Artifacts.toml", "src", "ext", "native", "web")
        ispath(joinpath(source, part)) && cp(joinpath(source, part), joinpath(copy, part); follow_symlinks = true)
    end
    main = joinpath(copy, "src", "WgpuMakie.jl")
    text = replace(read(main, String), "\r\n" => "\n")
    chmod(main, 0o644); write(main, change(text))
    toml = replace(read(joinpath(copy, "Project.toml"), String), r"\[sources\].*?\n\n"s => "")
    write(joinpath(copy, "Project.toml"), toml)
    manifest = joinpath(source, "Manifest.toml")
    isfile(manifest) && cp(manifest, joinpath(copy, "Manifest.toml"))
    script = "using Pkg; Pkg.instantiate(io = devnull); Pkg.precompile([\"Makie\", \"MsgPack\", \"wgpu_native_jll\", \"GLFW_jll\", \"PNGFiles\"]; io = devnull); t = time(); Base.compilecache(Base.identify_package(\"WgpuMakie\")); println(round(time() - t; digits = 1))"
    withenv("JULIA_PKG_PRECOMPILE_AUTO" => "0") do
        println("RESULT compile ", name, ": ", readlines(`$(Base.julia_cmd()) --project=$copy -e $script`)[end], " s"); flush(stdout)
    end
end

# The parts of the website whose figures are built by themselves: the home page, the page `pipeline`, and each demo. `stale_parts` finds those that have to be built again.
#
#     scripts/*.jl          ──▶ the part "home"        ──▶ all folders in figures that are not of a demo
#     demos/<demo>/*.jl     ──▶ the part "<demo>"      ──▶ figures/<demo>
#     pipeline/*.jl         ──▶ the part "pipeline"    ──▶ figures/pipeline
#     src, web, gen/core    ──▶ the part "viewer"      ──▶ the web viewer and the viewer for files, with which all others are saved
#
# After a part is built, `figures/built/<part>` holds a hash of the files that it was made from. A part is built again when the hash is another one.
#
#     julia scripts/parts.jl      prints the parts that have to be built
using SHA: SHA256_CTX, update!, digest!

const WEBSITE = dirname(@__DIR__)
const PKG = abspath(get(ENV, "WGPUMakie_DIR", joinpath(dirname(WEBSITE), "wgpumakie")))
const BUILT = joinpath(WEBSITE, "figures", "built")

demos() = filter(name -> isfile(joinpath(WEBSITE, "demos", name, "figures.jl")), readdir(joinpath(WEBSITE, "demos")))
# The folder of a part. The scripts of the home page are in `scripts`.
folder_of(part) = part == "home" ? "scripts" : part == "pipeline" ? "pipeline" : "demos/$part"
# The files that git has or would add, without those that a build made.
files_in(repo, paths...) = [(repo, file) for file in sort(readlines(`git -C $repo ls-files --cached --others --exclude-standard -- $(collect(paths))`))]
is_figure_code((_, file)) = !endswith(file, r"\.(js|mjs|css|html|json|webp|mp4|webm)")
const VIEWER = files_in(PKG, "Project.toml", "src", "web", "gen/core")
# What the figures of all parts can use, besides the viewer
const SHARED = [
    files_in(PKG, "examples/11_fluid.jl", "examples/12_blob.jl")
    files_in(WEBSITE, "scripts/Project.toml", "scripts/page.jl", "scripts/random-walk.jl")
]

function files_of(part)
    part == "viewer" && return VIEWER
    own = files_in(WEBSITE, folder_of(part))
    return unique([VIEWER; SHARED; filter(is_figure_code, own)])
end
function hash_of(part)
    context = SHA256_CTX()
    for (repo, file) in files_of(part)
        path = joinpath(repo, file)
        ## git still lists a file that was deleted without telling it.
        isfile(path) && update!(context, [codeunits("$file\0"); read(path)])
    end
    ## Small figures for tests must not stay when the full ones are asked for.
    part == "viewer" || update!(context, codeunits(join((get(ENV, name, "") for name in ("STARS", "POINTS", "MARKERS")), " ")))
    return bytes2hex(digest!(context))
end
function is_stale(part)
    file = joinpath(BUILT, part)
    return !isfile(file) || read(file, String) != hash_of(part)
end
stale_parts() = filter(is_stale, ["viewer"; "home"; "pipeline"; demos()])
mark_built(part) = write(joinpath(mkpath(BUILT), part), hash_of(part))

abspath(PROGRAM_FILE) == @__FILE__() && println(join(stale_parts(), " "))

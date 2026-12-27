# The parts of the website whose figures are built by themselves: the home page, and each demo. `stale_parts` finds those that have to be built again.
#
#     website/scripts/*.jl          ──▶ the part "home"        ──▶ all folders in website/figures that are not of a demo
#     website/demos/<demo>/*.jl     ──▶ the part "<demo>"      ──▶ website/figures/<demo>
#     src, web, gen/core            ──▶ the part "viewer"      ──▶ the web viewer and the viewer for files, with which all others are saved
#
# After a part is built, `website/figures/built/<part>` holds a hash of the files that it was made from. A part is built again when the hash is another one.
#
#     julia website/scripts/parts.jl      prints the parts that have to be built
using SHA: SHA256_CTX, update!, digest!

const WEBSITE = dirname(@__DIR__)
const ROOT = dirname(WEBSITE)
const BUILT = joinpath(WEBSITE, "figures", "built")

demos() = filter(name -> isfile(joinpath(WEBSITE, "demos", name, "figures.jl")), readdir(joinpath(WEBSITE, "demos")))
# The files that git has or would add, without those that a build made.
files_in(paths...) = sort(readlines(`git -C $ROOT ls-files --cached --others --exclude-standard -- $(collect(paths))`))
is_figure_code(file) = !endswith(file, r"\.(js|mjs|css|html|json|webp|mp4|webm)")
const VIEWER = files_in("Project.toml", "src", "web", "gen/core")
# What the figures of all parts can use, besides the viewer
const SHARED = files_in("examples/11_fluid.jl", "examples/12_blob.jl", "website/scripts/Project.toml", "website/scripts/page.jl", "website/scripts/random-walk.jl")

function files_of(part)
    part == "viewer" && return VIEWER
    own = part == "home" ? files_in("website/scripts") : files_in("website/demos/$part")
    return unique([VIEWER; SHARED; filter(is_figure_code, own)])
end
function hash_of(part)
    context = SHA256_CTX()
    for file in files_of(part)
        path = joinpath(ROOT, file)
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
stale_parts() = filter(is_stale, ["viewer"; "home"; demos()])
mark_built(part) = write(joinpath(mkpath(BUILT), part), hash_of(part))

abspath(PROGRAM_FILE) == @__FILE__() && println(join(stale_parts(), " "))

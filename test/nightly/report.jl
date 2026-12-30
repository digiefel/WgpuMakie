# Add the measurements of one night to the history, which the webpage of the report shows.
#
#     julia --project=test/nightly test/nightly/report.jl <measurements> <history> <commit before> <commit now> <date>
#
# <measurements> has a folder for each group, such as `lines`. In it, `before-1` and `before-2` are the two runs of the older commit, and `now-1` and `now-2` those of
# the newer one. <history> is a checkout of the branch `nightly`:
#
#     history.json    {"nights": [{"date": "2026-12-31", "before": "17c481a…", "now": "932a9fb…", "changes": ["Fix … (#164)", …]}, …],
#                      "plots": {"lines! in 2D, …": [null, {"ms": [[5.1, 5.2], [6.3, 6.2]], "mb": [48.1, 48.1], "pixels": 1200, "pictures": ["86ab…", "91fc…"]}, …], …}}
#     pictures/       the old and the new picture of each plot that changed in the last 30 nights, at half their size
#
# The entries of a plot follow the nights. In `ms` and `mb`, the first value belongs to the older commit and the second one to the newer commit, and `ms` has the time of
# both runs, or is empty. If a commit didn't draw the plot, its value in `mb` is `null`. `pixels`, the number of pixels that changed, and `pictures` are there only if the picture changed.
using JSON, PNGFiles, Statistics
using PNGFiles.ImageCore: RGB, N0f8

const MEASUREMENTS, HISTORY, BEFORE, NOW, DATE = ARGS

"The measurements of each plot in one run, by name."
function run_of(version, number)
    plots = Dict{String, Any}()
    for group in readdir(MEASUREMENTS; join = true)
        path = joinpath(group, "$version-$number", "results.jsonl")
        isfile(path) && foreach(line -> (plot = JSON.parse(line); plots[plot["name"]] = plot), eachline(path))
    end
    return plots
end
const RUNS = Dict(version => [run_of(version, number) for number in 1:2] for version in ("before", "now"))

# The hard plots and those of Makie's own tests are small: most frames take 1 to 20 ms, and on GitHub's Macs, which are virtual, that differs by a fifth and more between two runs
# of the same commit. The median of a group differs less, so the report has only that, as if it were one more plot.
for (prefix, median_name) in ("hard: " => "Hard plots, median of all", "Makie: " => "Makie's own tests, median of all plots")
    runs = [run for runs in values(RUNS) for run in runs]
    names = filter(startswith(prefix), intersect(keys.(runs)...))
    for run in runs
        isempty(names) || (run[median_name] = Dict(key => median(run[name][key] for name in names) for key in ("ms", "mb")))
        foreach(((name, plot),) -> startswith(name, prefix) && delete!(plot, "ms"), run)
    end
end

values_of(version, name, key) = [run[name][key] for run in RUNS[version] if haskey(run, name) && haskey(run[name], key)]
smallest(values) = isempty(values) ? nothing : minimum(values)

"The saved picture with this name, from any run."
function picture_of(name)
    paths = (joinpath(run, "pictures", "$name.png") for group in readdir(MEASUREMENTS; join = true) for run in readdir(group; join = true))
    return RGB{N0f8}.(PNGFiles.load(first(Iterators.filter(isfile, paths))))
end
"Save `picture` at half its size: each pixel is the average of 2 x 2 pixels."
function save_half(name, picture)
    half = [sum(RGB{Float32}, view(picture, y:y + 1, x:x + 1)) / 4 for y in 1:2:size(picture, 1) - 1, x in 1:2:size(picture, 2) - 1]
    PNGFiles.save(joinpath(mkpath(joinpath(HISTORY, "pictures")), "$name.png"), RGB{N0f8}.(half))
end

function entry_of(name)
    entry = Dict{String, Any}("ms" => [values_of(version, name, "ms") for version in ("before", "now")], "mb" => [smallest(values_of(version, name, "mb")) for version in ("before", "now")])
    before, now = (values_of(version, name, "picture") for version in ("before", "now"))
    # Some plots of Makie's tests look different each time. A picture has changed only if no run of the older commit gave a picture of the newer one.
    if !isempty(before) && !isempty(now) && isdisjoint(before, now)
        old, new = picture_of(first(before)), picture_of(first(now))
        entry["pixels"] = size(old) == size(new) ? count(old .!= new) : length(new)
        entry["pictures"] = [first(before), first(now)]
        save_half(first(before), old)
        save_half(first(now), new)
    end
    return entry
end

path = joinpath(HISTORY, "history.json")
history = isfile(path) ? JSON.parsefile(path) : Dict("nights" => [], "plots" => Dict())
changes = readlines(`git log --first-parent --format=%s $BEFORE..$NOW -- src gen Project.toml`)
push!(history["nights"], (; date = DATE, before = BEFORE, now = NOW, changes))
names = union(keys(history["plots"]), (keys(run) for runs in values(RUNS) for run in runs)...)
for name in names
    entries = get!(history["plots"], name, Any[])
    append!(entries, fill(nothing, length(history["nights"]) - 1 - length(entries)))
    push!(entries, any(run -> haskey(run, name), Iterators.flatten(values(RUNS))) ? entry_of(name) : nothing)
end
open(io -> JSON.print(io, history), path, "w")

# Delete the pictures of older nights.
shown = Set(picture for entries in values(history["plots"]) for entry in last(entries, 30) if !isnothing(entry) for picture in get(entry, "pictures", []))
folder = joinpath(HISTORY, "pictures")
isdir(folder) && foreach(file -> first(splitext(file)) in shown || rm(joinpath(folder, file)), readdir(folder))

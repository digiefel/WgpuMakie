# Compile functions that make vectors and texts, and save what they return in Julia for the same numbers. `test.mjs` runs the compiled
# functions in Chromium and compares.
#
#     julia --project=gen/functions gen/functions/test.jl <folder>
#     node gen/functions/test.mjs <folder>
using Makie, Random
include("compile.jl")

# Each function gets the limits of an axis, and writes ticks at `out`: how many there are, their places, and their labels. It returns
# the number of bytes.
function write_ticks(out, places, labels)
    unsafe_store!(Ptr{Int64}(out), length(places))
    for (i, place) in enumerate(places)
        unsafe_store!(Ptr{Float64}(out), Float64(place), i + 1)
    end
    bytes = 8 + 8 * length(places)
    for label in labels, byte in codeunits(label * "\n")
        unsafe_store!(out, byte, bytes += 1)
    end
    return bytes % Int32
end
const automatic = Makie.automatic

# What a user writes as `xtickformat` and `xticks`.
degrees(values) = string.(values, "°")
five_ticks(low, high) = (values = low .+ (high - low) / 4 .* (0:4); (values, string.(round.(values; sigdigits = 3), " s")))

label_with_unit(low, high, out) = write_ticks(out, Makie.get_ticks(automatic, identity, degrees, low, high)...)
ticks_of_user(low, high, out) = write_ticks(out, Makie.get_ticks(five_ticks, identity, automatic, low, high)...)
# Makie's own ticks, with labels without powers of ten.
function ticks_of_makie(low, high, out)
    places = Makie.get_tickvalues(automatic, identity, low, high)
    return write_ticks(out, places, Makie.format_ticks_plain(places))
end
ticks_of_log_axis(low, high, out) = write_ticks(out, Makie.get_tickvalues(automatic, log10, exp10(low % 3), exp10(low % 3 + 1 + abs(high % 4))), ())

# Other code of Julia's library: a dictionary, sorting, and texts.
function count_words(low, high, out)
    counts = Dict{String, Int}()
    for word in split(join(("w" * string(trunc(Int, low * i) % 7) for i in 1:40), " "))
        counts[String(word)] = get(counts, String(word), 0) + 1
    end
    words = sort!(collect(keys(counts)); by = word -> (-counts[word], word))
    return write_ticks(out, [counts[word] for word in words], uppercase.(words))
end
# A number that is not whole ends the calculation, as it is an error in Julia.
whole(low, high, out) = write_ticks(out, [Int(low)], ())

const TICKS = Tuple{Float64, Float64, Ptr{UInt8}}
const FUNCTIONS = [label_with_unit, ticks_of_user, ticks_of_makie, ticks_of_log_axis, count_words, whole]

folder = ARGS[1]
generator = MersenneTwister(1)
limits = map(1:500) do _
    width = exp10(12 * rand(generator) - 6)
    low = 3 * width * (2 * rand(generator) - 1)
    return (low, low + width)
end
append!(limits, [(0.0, 10.0), (-180.0, 180.0), (5.0, 25.0)])
buffer = zeros(UInt8, 1 << 16)
report(name, seconds, path) = println(rpad(name, 20), round(seconds; digits = 1), " s, ", round(filesize(path) / 1000; digits = 1), " kB")
for f in FUNCTIONS
    path = joinpath(folder, "$(nameof(f)).wasm")
    seconds = @elapsed left_out = compile_for_page(path, [(f, TICKS)])
    report(nameof(f), seconds, path)
    isempty(left_out) || println("    ends the calculation if it calls ", join(left_out, ", "))
    open(joinpath(folder, "$(nameof(f)).txt"), "w") do file
        for (low, high) in limits
            bytes = try
                GC.@preserve buffer f(low, high, pointer(buffer))
            catch
                0
            end
            println(file, reinterpret(UInt64, low), " ", reinterpret(UInt64, high), " ", bytes2hex(view(buffer, 1:bytes)))
        end
    end
end
path = joinpath(folder, "together.wasm")
report("all in one file", @elapsed(compile_for_page(path, [(f, TICKS) for f in FUNCTIONS])), path)

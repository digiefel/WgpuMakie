# A random walk that a graphics card can compute: the line with ten million points, and the one with a million points of the presentation.

# A number from -1 to 1 for each pair of whole numbers.
function chance(a::Int32, b::Int32)
    h = reinterpret(UInt32, a) * 0x9e3779b1 + reinterpret(UInt32, b) * 0x85ebca77 + 0x00000007
    h = (h ⊻ (h >> 15)) * 0x2c1b3c6d
    h = (h ⊻ (h >> 12)) * 0x297a2d39
    h = h ⊻ (h >> 15)
    return Float32(h >> 8) / 8.388608f6 - 1
end
# The value after `k` steps. A sum over all steps before would take a graphics card ten million rounds. This is Paul Lévy's construction, which gives each point by
# itself: the walk begins as a straight line, and in each of 24 levels the middle of each piece moves up or down by chance.
#
#     level 24    ─────────        level 23    ／＼___       …      level 1     all points
#
function height_after(k::Int32)
    sum = 0.0f0
    for level in Int32(1):Int32(24)
        long = Int32(1) << level
        share = Float32(k & (long - Int32(1))) / Float32(long)
        sum += 0.5f0 * sqrt(Float32(long)) * (1 - abs(2share - 1)) * chance(k >> level, level)
    end
    return sum
end

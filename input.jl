# Can a program see that the user did something without asking AppKit? julia input.jl. It opens no window, runs for 20 seconds, and reads only
# how many events of each kind there were on this Mac, not what they were.
const GRAPHICS = "/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics"
const SESSION, ANY = 0, typemax(UInt32)
count_of(kind) = @ccall GRAPHICS.CGEventSourceCounterForEventType(SESSION::Int32, kind::UInt32)::UInt32
const KINDS = ("any" => ANY, "moves" => 5, "presses" => 1, "drags" => 6, "scrolls" => 22, "keys" => 10, "gestures" => 29, "pinches" => 30)
counts() = [count_of(kind) for (_, kind) in KINDS]
counts()
println("One question takes ", round(minimum((@elapsed count_of(ANY)) for _ in 1:1000) * 1e6; digits = 2), " µs at least, and ",
    round(sum((sleep(0.008); @elapsed count_of(ANY)) for _ in 1:200) / 200 * 1e6; digits = 1), " µs on average after a pause")
for second in 1:20
    before = counts()
    sleep(1)
    println(second, " s: ", join((string(name, " ", after - first) for ((name, _), first, after) in zip(KINDS, before, counts())), ", "))
end

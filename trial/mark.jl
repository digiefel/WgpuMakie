# How many points does a frame still finish, and does the mark say when it didn't? " OK" or " NO" comes from finish! in host.jl.
using WgpuMakie, Random
WgpuMakie.activate!()
Random.seed!(1)
note(x...) = (println(stderr, x...); flush(stderr))
msaa, size = parse(Bool, ARGS[1]), Tuple(parse.(Int, split(ARGS[2], "x")))
for n in (1_000_000, 5_000_000, 7_000_000, 10_000_000)
    walk = cumsum(randn(Point2f, n))
    fig = Scene(; size, camera = campixel!)
    low, high = extrema(reinterpret(Float32, walk))
    lines!(fig, [(p .- low) ./ (high - low) .* Vec2f(size) for p in walk]; color = :red)
    note("== msaa $msaa size $size points $n")
    WgpuMakie.activate!(; msaa)
    for i in 1:2
        t = @elapsed img = Makie.colorbuffer(fig; px_per_unit = 1)
        note("   red ", count(c -> Makie.red(c) > 0.8 && Makie.green(c) < 0.3, img), " magenta ", count(c -> Makie.red(c) > 0.8 && Makie.blue(c) > 0.8 && Makie.green(c) < 0.3, img), "  ", round(1000t), " ms")
    end
end

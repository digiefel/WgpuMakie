# Does a frame with very many triangles stay whole? Writes how many pixels are not white.
using WgpuMakie, Random
using Makie: GeometryBasics
Random.seed!(1)
kind, n, msaa = ARGS[1], parse(Int, ARGS[2]), parse(Bool, ARGS[3])
WgpuMakie.activate!(; msaa)
size = (3024, 1720)
fig = Scene(; size, camera = campixel!)
place(n) = [rand(Point2f) .* Vec2f(size) for _ in 1:n]
if kind == "mesh"        # n triangles of 20 pixels, anywhere
    corners = [p + 20 * rand(Vec2f) for p in place(n) for _ in 1:3]
    mesh!(fig, corners, [GeometryBasics.GLTriangleFace(3i - 2, 3i - 1, 3i) for i in 1:n]; color = :red, shading = NoShading)
elseif kind == "surface" # n triangles in one grid
    m = round(Int, sqrt(n / 2))
    surface!(fig, range(0, size[1], m), range(0, size[2], m), 100 .* rand(Float32, m, m); shading = NoShading)
elseif kind == "scatter"
    scatter!(fig, place(n); color = :red, markersize = 10)
elseif kind == "segments"
    linesegments!(fig, place(2n); color = :red)
else
    lines!(fig, place(n); color = :red)
end
for i in 1:2
    t = @elapsed img = Makie.colorbuffer(fig; px_per_unit = 1)
    r, g, b = Makie.red, Makie.green, Makie.blue
    println(stderr, "   $kind $n msaa $msaa: ", count(c -> min(r(c), g(c), b(c)) < 0.9, img), " drawn, ", count(c -> max(r(c), g(c), b(c)) < 0.05, img), " black, ",
        count(c -> r(c) > 0.8 && b(c) > 0.8 && g(c) < 0.3, img), " magenta, ", round(Int, 1000t), " ms")
end

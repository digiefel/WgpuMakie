# The markers of the scatter plot become the particles of a thick fluid without gravity. They attract each other, and the blob moves by itself.
# All of it is computed on the graphics card, by the functions below: WebGPU.jl turns them into shaders, and WgpuMakie runs them 60 times per second.
#
# The particles act on each other through a grid of cells around the blob. In each step
#
#   1. every particle adds itself to its cell, so that the cells know how many particles they have and how these move. Then each cell takes in
#      a share of its neighbors, which makes the grid smooth.
#   2. every particle looks at the cells around it. It takes on some of their velocity, which makes the fluid thick. Where there are more
#      particles than the fluid wants, it is pushed away, and where there are fewer, such as at the surface, it is drawn in.
using WgpuMakie, WebGPU
using WgpuMakie: Add, Animation, Each, Shader, play!

# The grid has SIDE cells along each side, and covers REACH in each direction from the middle of the blob.
const SIDE, REACH = Int32(64), 1.5f0
const CELL = 2REACH / SIDE
# The radius of the blob at rest. Velocities are in units of the figure per step.
const RADIUS = 0.7f0
# The grid adds whole numbers. A velocity of 1 is this many.
const PARTS = 2.0f0^18
const ONE = Int32(1)

# ## The scatter plot

# The clouds of the scatter plot: the middle of each, its width, and the value in its middle.
const CLOUDS = [Vec4f(-0.75, -0.42, 0.17, 0.75), Vec4f(0.62, -0.4, 0.2, 0.95), Vec4f(0.1, 0.02, 0.17, -0.8), Vec4f(-0.62, 0.4, 0.15, -0.65), Vec4f(0.62, 0.44, 0.17, 0.6), Vec4f(-0.05, 0.52, 0.1, 0.3)]

# The place of marker `i` in the scatter plot, and its value: it lies in one of the clouds, by chance.
function measured(now, i)
    cloud = now.clouds[ONE + unsafe_trunc(Int32, 0.9999f0 * random(i, 1.0f0, ONE) * length(now.clouds))]
    far, way = sqrt(-2 * log(1 - 0.995f0 * random(i, 1.0f0, 2ONE))), 2 * Float32(pi) * random(i, 1.0f0, 3ONE)
    place = Point3f(cloud[1] + cloud[3] * far * cos(way), cloud[2] + cloud[3] * far * sin(way), 0)
    return place, cloud[4] * exp(-far^2 / 6) + 0.1f0 * random(i, 1.0f0, 4ONE)
end
function begin_measured(now, i)
    place, value = measured(now, i)
    return (; positions = i <= now.count ? place : AWAY, color = value, velocity = Vec3f(0))
end
empty_grid(now, x, y, z) = (; grid = Vec4f(0))

# Where the markers wait that the user doesn't want.
const AWAY = Point3f(1.0f6, 0, 0)
is_away(place) = place[1] > 1.0f5

# A number from 0 to 1 that looks random.
function random(i, seed, k)
    bits = xor(i % UInt32 * 0x9e3779b1, reinterpret(UInt32, seed) + k % UInt32 * 0x7f4a7c15)
    bits = xor(bits, bits >> 15) * 0x85ebca77
    bits = xor(bits, bits >> 13) * 0xc2b2ae3d
    return Float32(xor(bits, bits >> 16) >> 8) / 2.0f0^24
end

# ## The grid

# The clock has two entries: how many steps there have been, and how far the blob glows, from 0 to 1.
tick(now, i) = (; clock = i == ONE ? now.clock[i] + 1.0f0 : clamp(now.clock[i] + (now.alive > 0.5f0 ? 1.0f0 / 180 : -1.0f0 / 30), 0.0f0, 1.0f0))

empty_cells(now, x, y, z) = (; found = (Int32(0), Int32(0), Int32(0), Int32(0)))
function join_cell(now, i)
    place, velocity = now.positions[i], now.velocity[i]
    ## A particle between two cells joins one of them by chance, more often the nearer one. Otherwise the grid would show in the fluid.
    chance = Vec3f(random(i, now.clock[1], ONE), random(i, now.clock[1], 2ONE), random(i, now.clock[1], 3ONE))
    cell = floor.(Int32, (clamp.(place, -9.0f0, 9.0f0) .+ REACH) ./ CELL .+ chance .- 0.5f0) .+ ONE
    is_inside = !is_away(place) && all(ONE .<= cell .<= SIDE)
    moves = unsafe_trunc.(Int32, PARTS .* velocity)
    return (; found = Add(Tuple(clamp.(cell, ONE, SIDE)), is_inside ? (ONE, moves[1], moves[2], moves[3]) : (Int32(0), Int32(0), Int32(0), Int32(0))))
end

# Each cell takes in a share of its neighbors along x, then along y, and then along z. `grid` has the density, where 1 is that of the fluid at rest,
# and the density times the velocity.
function smooth_x(now, x, y, z)
    ## So many particles does a cell have in a ball of all of them.
    at_rest = now.count * CELL^3 / (4.0f0 / 3 * Float32(pi) * RADIUS^3)
    return (; grid = shares(k -> (cell = Vec4f(now.found[near(x + k), y, z]); Vec4f(cell[1], cell[2] / PARTS, cell[3] / PARTS, cell[4] / PARTS) / at_rest)))
end
smooth_y(now, x, y, z) = (; grid = shares(k -> now.grid[x, near(y + k), z]))
smooth_z(now, x, y, z) = (; grid = shares(k -> now.grid[x, y, near(z + k)]))
shares(at) = (at(-2ONE) + at(2ONE)) / 16 + (at(-ONE) + at(ONE)) / 4 + 0.375f0 * at(Int32(0))
near(x) = clamp(x, ONE, SIDE)

# The grid at a place between the middles of eight cells, and how its density changes along x, y and z.
function look(now, place)
    at = clamp.((place .+ REACH) ./ CELL .+ 0.5f0, 1.0f0, Float32(SIDE) - 0.001f0)
    low = unsafe_trunc.(Int32, at)
    x, y, z = at .- low
    cell(i, j, k) = now.grid[low[1] + i, low[2] + j, low[3] + k]
    O = Int32(0)
    a, b, c, d = cell(O, O, O), cell(ONE, O, O), cell(O, ONE, O), cell(ONE, ONE, O)
    e, f, g, h = cell(O, O, ONE), cell(ONE, O, ONE), cell(O, ONE, ONE), cell(ONE, ONE, ONE)
    front, back = between(between(a, b, x), between(c, d, x), y), between(between(e, f, x), between(g, h, x), y)
    slope = Vec3f(
        between(between(b[1] - a[1], d[1] - c[1], y), between(f[1] - e[1], h[1] - g[1], y), z),
        between(between(c[1] - a[1], d[1] - b[1], x), between(g[1] - e[1], h[1] - f[1], x), z),
        back[1] - front[1],
    )
    return between(front, back, z), slope
end
between(a, b, share) = a + (b - a) * share

# ## The particles

function move(now, i)
    place, velocity, time = now.positions[i], now.velocity[i], now.clock[1] / 60
    i <= now.count || return (; positions = AWAY, velocity = Vec3f(0))
    if is_away(place)
        ## A new particle begins where another one is.
        place = now.positions[clamp(unsafe_trunc(Int32, random(i, now.clock[1], 7ONE) * now.count), ONE, length(now.positions) % Int32)]
        is_away(place) && (place = measured(now, i)[1])
    end
    cell, slope = look(now, place)
    density = cell[1]

    ## The particles around it take it along.
    around = Vec3f(cell[2], cell[3], cell[4]) / max(density, 0.001f0)
    velocity += now.thickness * min(5 * density, 1.0f0) * (around - velocity)
    ## Out of where it is too full, and into where the others are.
    velocity -= now.pressure * clamp(density - 1, -0.6f0, 8.0f0) / max(density, 0.3f0) * slope
    ## All others attract it: for a ball, this is a force that grows with the distance from the middle.
    velocity -= now.attraction * place
    ## Five muscles wander through the blob and attract what is around them.
    for k in ONE:Int32(5)
        way = muscle(k, time) - place
        velocity += now.muscles * exp(-sum(abs2, way) / 0.18f0) * way
    end
    ## A slow current inside, so that the surface is always new.
    velocity += now.current * Vec3f(
        sin(4 * place[3] + 0.31f0 * time) + cos(4 * place[2] - 0.23f0 * time),
        sin(4 * place[1] + 0.27f0 * time) + cos(4 * place[3] + 0.19f0 * time),
        sin(4 * place[2] - 0.29f0 * time) + cos(4 * place[1] + 0.33f0 * time),
    )
    ## The pointer pushes what is near it.
    velocity += 0.3f0 * exp(-sum(abs2, place - now.pointer) / 0.05f0) * (now.push - velocity) * (sum(abs2, now.push) > 0)
    velocity *= 0.96f0
    ## Not farther than a cell in one step.
    velocity *= min(1.0f0, 0.8f0 * CELL / (length_of(velocity) + 1.0f-6))
    velocity *= now.alive

    ## Each particle also trembles, which smooths out folds. The fuller it is around it, the more: so the flat scatter plot soon becomes thick.
    shake = Vec3f(random(i, time, ONE), random(i, time, 2ONE), random(i, time, 3ONE)) .- 0.5f0
    place += velocity + now.trembling * (0.004f0 + 0.012f0 * clamp(density - 1, 0.0f0, 3.0f0)) * now.alive * shake
    ## In the scatter plot, each marker goes to its place.
    place += 0.08f0 * (1 - now.alive) * (measured(now, i)[1] - place)
    return (; positions = Point3f(place), velocity)
end
length_of(v) = sqrt(sum(abs2, v))
# Muscle `k` wanders on a path of its own.
function muscle(k, time)
    turn = 2.4f0 * k
    return 0.62f0 * Vec3f(sin(0.61f0 * time + turn) * cos(0.23f0 * time + k), sin(0.47f0 * time + 2 * turn), cos(0.53f0 * time + 3 * turn) * sin(0.31f0 * time + k))
end

# The color is a step of its own, because a shader can use at most 8 arrays in a browser.
function shine(now, i)
    value = measured(now, i)[2]
    ## The surface is where the density changes most, and it looks to where the density falls. What moves fast glows.
    slope = look(now, now.positions[i])[2]
    steep = length_of(slope)
    surface = clamp(6 * steep - 0.2f0, 0.0f0, 1.0f0)
    facing = max(-sum(slope .* now.light) / (steep + 0.001f0), 0.0f0)
    light = clamp(0.12f0 + surface * (0.05f0 + 0.75f0 * facing^2) + now.glow * length_of(now.velocity[i]), 0.0f0, 1.0f0)
    ## A marker leaves the scatter plot with the color of its value. Within three seconds, it takes that of the light.
    share = now.clock[2]^2 * (3 - 2 * now.clock[2])
    return (; color = now.color[i] + 0.12f0 * (between(value, 2 * light - 1, share) - now.color[i]))
end

# ## The figure

function living_blob(particles = 1_000_000; count = 400_000, size = (900, 700), parameters...)
    figure = Figure(; size, figure_padding = 0, backgroundcolor = "#0b0b0e")
    ## The camera looks at the plane of the scatter plot from the front, 3 units away. There, 300 units of the figure are one unit of the plot.
    scale, far = 300, 3.0
    middle = Vec2f(size) / 2
    axis = Axis(figure; bbox = BBox(middle[1] - 1.25scale, middle[1] + 1.25scale, middle[2] - 0.9scale, middle[2] + 0.9scale), limits = (-1.25, 1.25, -0.9, 0.9))
    scene = LScene(figure[1, 1]; show_axis = false, scenekw = (; clear = false))
    plot = scatter!(
        scene, zeros(Point3f, particles); color = zeros(Float32, particles), colorrange = (-1, 1),
        colormap = ["#17123f", "#3b1c8c", "#b5307a", "#ff8a3c", "#fff1c9"], markersize = 2, marker = :rect,
    )
    ## 0 in the scatter plot and 1 in the blob.
    alive = Observable(0.0)
    fluid = Animation(;
        elements = (tick, empty_cells, Each(:positions, join_cell), smooth_x, smooth_y, smooth_z, move, shine),
        start = (begin_measured, empty_cells, empty_grid),
        state = (;
            velocity = zeros(Vec3f, particles), clouds = CLOUDS, clock = [0.0f0, 0.0f0],
            found = Array{NTuple{4, Int32}}(undef, SIDE, SIDE, SIDE), grid = Array{Vec4f}(undef, SIDE, SIDE, SIDE),
        ),
        parameters = (;
            alive, count = Float64(count), thickness = 0.35, pressure = 0.016, attraction = 0.0005, muscles = 0.002, current = 0.0001,
            trembling = 1.0, glow = 10.0, light = Vec3f(-0.5, 0.6, 0.62), pointer = Vec3f(0), push = Vec3f(0), parameters...,
        ),
    )
    play!(figure, Shader(plot => fluid))
    cameracontrols(scene).fov[] = 2atand(size[2] / 2scale / far)
    update_cam!(scene.scene, Vec3f(0, 0, far), Vec3f(0), Vec3f(0, 1, 0))
    return figure, axis, plot, alive
end

# Let the markers go, or bring them back into the scatter plot. The axis fades meanwhile.
function to_blob!((figure, axis, plot, alive))
    play!(figure; duration = 1) do
        axis.blockscene.visible = false
        alive[] = 1.0
    end
end
function to_scatter!((figure, axis, plot, alive))
    play!(figure; duration = 1) do
        axis.blockscene.visible = true
        alive[] = 0.0
    end
end

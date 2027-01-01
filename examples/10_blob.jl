# A living blob: a million particles that attract each other, like a ball of a thick fluid without gravity, and move by themselves.
#
# The particles act on each other through a grid of cells around the blob. In each step
#
#   1. every particle adds itself to its cell, so that the cells know how many particles they have and how these move. Then each cell mixes
#      with its neighbors, which makes the grid smooth.
#   2. every particle looks at the cells around it. It takes on some of their velocity, which makes the fluid thick. Where there are too many
#      particles, it is pushed away, and where there are too few, such as at the surface, it is drawn in.
#
# All particles also attract each other from afar, which pulls the blob together. The blob moves by itself because a few muscles, places that attract
# the particles around them, wander through it.
using WgpuMakie, WebGPU
using WgpuMakie: Add, Animation, Each, Shader, play!

# The grid has SIDE cells along each side, and covers REACH in each direction from the middle of the blob.
const SIDE, REACH = Int32(64), 1.5f0
const CELL = 2REACH / SIDE
# The radius of the blob at rest. Velocities are in units of the figure per step.
const RADIUS = 0.7f0
# The particles of a cell add up their velocities at the same time, which a graphics card can do only with whole numbers. So each velocity is multiplied
# by this number, and its fraction is left out.
const PARTS = 2.0f0^18
const ONE = Int32(1)

# How many steps there have been, for what changes with time.
tick(now, i) = (; clock = now.clock[i] + 1.0f0)

# ## The grid

empty_cells(now, x, y, z) = (; found = (Int32(0), Int32(0), Int32(0), Int32(0)))
function join_cell(now, i)
    place, velocity = now.positions[i], now.velocity[i]
    ## A particle between two cells joins one of them by chance, more often the nearer one. Otherwise the grid would show in the fluid.
    chance = Vec3f(random(i, now.clock[1], ONE), random(i, now.clock[1], 2ONE), random(i, now.clock[1], 3ONE))
    cell = floor.(Int32, (place .+ REACH) ./ CELL .+ chance .- 0.5f0) .+ ONE
    is_inside = all(ONE .<= cell .<= SIDE)
    moves = unsafe_trunc.(Int32, PARTS .* velocity)
    return (; found = Add(Tuple(clamp.(cell, ONE, SIDE)), is_inside ? (ONE, moves[1], moves[2], moves[3]) : (Int32(0), Int32(0), Int32(0), Int32(0))))
end

# A number from 0 to 1 that looks random.
function random(i, seed, k)
    bits = xor(i % UInt32 * 0x9e3779b1, reinterpret(UInt32, seed) + k % UInt32 * 0x7f4a7c15)
    bits = xor(bits, bits >> 15) * 0x85ebca77
    bits = xor(bits, bits >> 13) * 0xc2b2ae3d
    return Float32(xor(bits, bits >> 16) >> 8) / 2.0f0^24
end

# Each cell takes the mean of itself and its neighbors, first along x, then along y, and then along z. The near ones count more. `grid` has the
# density, where 1 is that of the fluid at rest, and the density times the velocity.
function smooth_x(now, x, y, z)
    ## How many particles a cell has on average when all of them form a ball.
    at_rest = length(now.positions) * CELL^3 / (4.0f0 / 3 * Float32(pi) * RADIUS^3)
    return (; grid = shares(k -> (cell = Vec4f(now.found[near(x + k), y, z]); Vec4f(cell[1], cell[2] / PARTS, cell[3] / PARTS, cell[4] / PARTS) / at_rest)))
end
smooth_y(now, x, y, z) = (; grid = shares(k -> now.grid[x, near(y + k), z]))
smooth_z(now, x, y, z) = (; grid = shares(k -> now.grid[x, y, near(z + k)]))
shares(at) = (at(-2ONE) + at(2ONE)) / 16 + (at(-ONE) + at(ONE)) / 4 + 0.375f0 * at(Int32(0))
near(x) = clamp(x, ONE, SIDE)

# What the grid has at any place, mixed from the eight cells around it, and how the density changes there along x, y and z.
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
    cell, slope = look(now, place)
    density = cell[1]

    ## The particles around it carry it along.
    around = Vec3f(cell[2], cell[3], cell[4]) / max(density, 0.001f0)
    velocity += now.thickness * min(5 * density, 1.0f0) * (around - velocity)
    ## If there are too many particles here, it is pushed to where there are fewer. If there are too few, it is drawn to where there are more.
    velocity -= now.pressure * clamp(density - 1, -0.6f0, 8.0f0) / max(density, 0.3f0) * slope
    ## All others attract it: for a ball, this is a force that grows with the distance from the middle.
    velocity -= now.gravity * place
    ## The muscles.
    for k in ONE:Int32(5)
        way = muscle(k, time) - place
        velocity += now.strength * exp(-sum(abs2, way) / 0.18f0) * way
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
    ## In one step, it moves by less than a cell.
    velocity *= min(1.0f0, 0.8f0 * CELL / (length_of(velocity) + 1.0f-6))
    velocity *= now.alive * (1 - now.pull)

    ## Each particle also wanders at random, which smooths out folds. The fuller it is around it, the more: so the flat scatter plot soon becomes thick.
    ## It takes another way only every 30 steps, and not all particles do so in the same step. With a new way in each step, the particle that is in front
    ## of the others at a place would change all the time, and the colors would flicker.
    turns = floor(now.clock[1] / 30 + random(i, 0.0f0, ONE))
    wander = Vec3f(random(i, turns, ONE), random(i, turns, 2ONE), random(i, turns, 3ONE)) .- 0.5f0
    place += velocity + (0.0008f0 + 0.0024f0 * clamp(density - 1, 0.0f0, 3.0f0)) * now.alive * (1 - now.pull) * wander
    place += now.pull * (now.places[i] - place)
    return (; positions = Point3f(place), velocity)
end

# The color is a step of its own, because a shader can use at most 8 arrays in a browser.
function glow(now, i)
    slope = look(now, now.positions[i])[2]
    ## The surface is where the density changes most, and it faces the side where the density falls. Light from the upper left falls on it, and
    ## what moves fast glows.
    steep = length_of(slope)
    surface = clamp(6 * steep - 0.2f0, 0.0f0, 1.0f0)
    facing = max(-sum(slope .* Vec3f(-0.5, 0.6, 0.62)) / (steep + 0.001f0), 0.0f0)
    light = 0.12f0 + surface * (0.05f0 + 0.75f0 * facing^2) + 10 * length_of(now.velocity[i])
    color = now.color[i] + 0.12f0 * now.alive * (clamp(light, 0.0f0, 1.0f0) - now.color[i])
    color += now.pull * (now.values[i] - color)
    return (; color)
end
length_of(v) = sqrt(sum(abs2, v))
# Muscle `k` wanders on a path of its own.
function muscle(k, time)
    turn = 2.4f0 * k
    return 0.62f0 * Vec3f(sin(0.61f0 * time + turn) * cos(0.23f0 * time + k), sin(0.47f0 * time + 2 * turn), cos(0.53f0 * time + 3 * turn) * sin(0.31f0 * time + k))
end

# ## The figure

# The steps, the arrays and the parameters of a blob whose particles begin at `places`, with the numbers `values` for their colors.
function blob(places, values; settings...)
    count = length(places)
    steps = (tick, empty_cells, Each(:positions, join_cell), smooth_x, smooth_y, smooth_z, move, glow)
    state = (;
        places = Vec3f.(places), values = Float32.(values), velocity = zeros(Vec3f, count), clock = [0.0f0],
        found = fill(ntuple(_ -> Int32(0), 4), SIDE, SIDE, SIDE), grid = zeros(Vec4f, SIDE, SIDE, SIDE),
    )
    parameters = (;
        pull = 0.0, alive = 1.0, pointer = Vec3f(0), push = Vec3f(0),
        thickness = 0.35, pressure = 0.016, gravity = 0.0005, strength = 0.002, current = 0.0001,
    )
    return steps, (; state, parameters = merge(parameters, settings))
end

# A scatter plot of a function f(x, y), which turns into the blob.
function living_blob(particles = 1_000_000; size = (900, 700))
    places = [Point3f(4 * rand() - 2, 2 * rand() - 1, 0) for _ in 1:particles]
    values = [0.5f0 + 0.5f0 * sin(3 * x) * cos(4 * y) for (x, y, _) in places]
    figure = Figure(; size, figure_padding = 0, backgroundcolor = :black)
    scene = LScene(figure[1, 1]; show_axis = false, scenekw = (; backgroundcolor = :black, clear = true))
    plot = scatter!(scene, places; color = values, colorrange = (0, 1), colormap = ["#0a0a2a", "#3b1c8c", "#b5307a", "#ff8a3c", "#fff1c9"], markersize = 3, marker = :rect)
    elements, settings = blob(places, values)
    animation = play!(figure, Shader(plot => Animation(; elements, settings...)))
    update_cam!(scene.scene, Vec3f(0, 0, 3.2), Vec3f(0), Vec3f(0, 1, 0))
    return figure, animation
end

figure, animation = living_blob()
screen = display(figure)
isinteractive() || wait(screen)

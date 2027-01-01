# A million particles in the wind behind a cylinder. The graphics card computes the fluid and the particles, in a window, a picture or a web page.
#
# The fluid is in a grid of cells. Fluid can move from a cell in nine directions: to the eight cells around it, or not at all. Each cell
# has nine numbers, one for each direction, which say how much of its fluid moves that way. In each step
#
#   1. the fluid moves: a cell gets each number from the neighbor on the other side of that direction.
#   2. what meets in a cell collides: the numbers come nearer to those of a fluid that moves evenly, with the same mass and momentum.
#
# These two rules together give the flow of a real fluid, such as the row of vortices behind the cylinder. This is the lattice Boltzmann method.
using WgpuMakie, WebGPU
using WgpuMakie: Animation, Shader, play!

# The nine directions, and the share of a fluid at rest that moves in each.
const EAST = Int32.((0, 1, 0, -1, 0, 1, -1, -1, 1))
const NORTH = Int32.((0, 0, 1, 0, -1, 1, 1, -1, -1))
const SHARE = Float32.((4 / 9, 1 / 9, 1 / 9, 1 / 9, 1 / 9, 1 / 36, 1 / 36, 1 / 36, 1 / 36))

# The nine numbers of a fluid that moves evenly. Speeds are in cells per step.
function even(density, velocity)
    return ntuple(Val(9)) do k
        along = 3 * (EAST[k] * velocity[1] + NORTH[k] * velocity[2])
        SHARE[k] * density * (1 + along + along^2 / 2 - 1.5f0 * (velocity[1]^2 + velocity[2]^2))
    end
end

# One step of the fluid in the cell (x, y).
function fluid(now, x, y)
    width, height = size(now.cells)
    here = Vec2f(x, y)
    if x == 1 || sum(abs2, here - now.cylinder) < now.radius^2
        ## Wind comes in at the left, and stands still in the cylinder.
        velocity = x == 1 ? Vec2f(now.wind, 0) : Vec2f(0)
        return (; cells = even(1.0f0, velocity), flow = velocity)
    end
    ## What moves here from the neighbors. At the right the fluid leaves, and the top and bottom are connected.
    numbers = ntuple(k -> now.cells[clamp(x - EAST[k], 1, width), mod1(y - NORTH[k], height)][k], Val(9))
    density = sum(numbers)
    velocity = Vec2f(sum(EAST .* numbers), sum(NORTH .* numbers)) / density
    ## The collisions. The thinner the fluid, the more they change.
    change = 1 / (3 * now.viscosity + 0.5f0)
    return (; cells = numbers .+ change .* (even(density, velocity) .- numbers), flow = velocity)
end

# One step of the particle i: it moves with the fluid around it.
function drift(now, i)
    width, height = size(now.flow)
    place = now.positions[i]
    ## The velocity between the middles of the four cells around it.
    x, y = floor(Int32, place[1]), floor(Int32, place[2])
    right, up = place[1] - x, place[2] - y
    flow(east, north) = now.flow[clamp(x + east, 1, width), mod1(y + north, height)]
    velocity = (1 - up) * ((1 - right) * flow(ZERO, ZERO) + right * flow(ONE, ZERO)) + up * ((1 - right) * flow(ZERO, ONE) + right * flow(ONE, ONE))
    place += now.steps * velocity
    is_covered = sum(abs2, place - now.cylinder) < now.radius^2
    if place[1] < width && !is_covered
        return (; positions = Point2f(place[1], mod(place[2], height)), color = now.color[i])
    end
    ## A particle that leaves at the right comes in again at the left, at the same height and with the color of that height. One that the
    ## cylinder covers comes back anywhere before the cylinder.
    if is_covered
        place = Point2f(1 + now.cylinder[1] * random(i, place[1]), height * random(i, place[2]))
    else
        place = Point2f(1 + now.steps * now.wind * random(i, place[1]), mod(place[2], height))
    end
    return (; positions = place, color = place[2])
end
# Whole numbers of 32 bits: those of 64 bits, such as 1, take the graphics card several operations.
const ZERO, ONE = Int32(0), Int32(1)

# A number from 0 to 1 that looks random.
function random(i, seed)
    bits = xor(i % UInt32, reinterpret(UInt32, seed)) * 0x9e3779b1
    bits = xor(bits, bits >> 15) * 0x85ebca77
    bits = xor(bits, bits >> 13) * 0xc2b2ae3d
    return Float32(xor(bits, bits >> 16) >> 8) / 2.0f0^24
end

# The start: a wind that blows a little up and down on its way, and particles everywhere. In a wind that is the same on both sides of the
# cylinder, the first vortex would take much longer to come.
function blow(now, x, y)
    velocity = now.wind * Vec2f(1, 0.3f0 * sinpi(6 * Float32(x) / size(now.cells, 1)))
    return (; cells = even(1.0f0, velocity), flow = velocity)
end
# Particles that come one after the other in the plot start near each other, in the same block of BLOCK x BLOCK cells. The graphics card draws
# them faster than in a random order, because it works on a small part of the picture at a time.
const BLOCK = Int32(8)
function spread(now, i)
    width, height = size(now.flow)
    columns, rows = width ÷ BLOCK, height ÷ BLOCK
    block = min(unsafe_trunc(Int32, Float32(i - ONE) / length(now.positions) * (columns * rows)), columns * rows - ONE)
    place = BLOCK * Point2f(block ÷ rows + random(i, 1.0f0), block % rows + random(i, 2.0f0))
    return (; positions = place, color = place[2])
end

function wind_tunnel(particles = 1_000_000; width = 512, height = 256, size = (1024, 512))
    figure = Figure(; size, figure_padding = 0, backgroundcolor = :black)
    axis = Axis(figure[1, 1]; limits = (1, width, 0, height), backgroundcolor = :black)
    hidedecorations!(axis)
    hidespines!(axis)
    plot = scatter!(axis, zeros(Point2f, particles); color = zeros(Float32, particles), colorrange = (0, height), colormap = [:royalblue, :skyblue, :white, :orange, :orangered], markersize = 2, marker = :circle)
    animation = Animation(;
        elements = (fluid, fluid, fluid, fluid, fluid, fluid, fluid, fluid, drift),
        start = (blow, spread),
        state = (; cells = Matrix{NTuple{9, Float32}}(undef, width, height), flow = Matrix{Vec2f}(undef, width, height)),
        parameters = (; cylinder = Vec2f(width / 5, height / 2 + 1), radius = height / 16, wind = 0.1, viscosity = 0.01, steps = 8.0),
    )
    return figure, play!(figure, Shader(plot => animation))
end

figure, animation = wind_tunnel()
screen = display(figure)
isinteractive() || wait(screen)

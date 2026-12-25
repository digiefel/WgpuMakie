# What the plots from the measurements to the blob share: their function, their places on the screen and their camera.
include("page.jl")

# The function that all plots show, over x from -2 to 2 and y from -1 to 1: a sum of hills and hollows, each with its x, y, height and width.
const HILLS = map(hill -> Float32.(hill), ((-1.1, -0.75, 0.8, 0.3), (0.5, -0.85, 1.0, 0.36), (1.4, -0.2, -0.9, 0.3), (-0.3, 0.05, -0.85, 0.32),
    (-1.35, 0.35, -0.7, 0.28), (0.75, 0.45, 0.95, 0.3), (-0.6, 0.7, 0.75, 0.24), (1.6, 0.75, 0.5, 0.22)))
height(x, y) = sum(((a, b, h, w),) -> h * exp(-((x - a)^2 + (y - b)^2) / (2 * w * w)), HILLS)

const COLORMAP = ["#17123f", "#3b1c8c", "#b5307a", "#ff8a3c", "#fff1c9"]
# How far something has come that begins at `from` and ends at `to`. It begins and ends at half speed, so that a plot hardly stops between two changes.
part(t, from, to) = (s = clamp((t - from) / (to - from), 0, 1); (s + smooth(s)) / 2)

const SCREENS = (
    desktop = (; size = (1440, 810), fontsize = 15, front = (120, 170, 1200, 360), top = (160, 80, 1120, 560), first = (-pi / 2 + 0.5, 0.5), second = (-pi / 2 - 0.35, 0.62)),
    phone = (; size = (390, 700), fontsize = 11, front = (46, 230, 324, 97.2), top = (46, 230, 324, 162), first = (-pi / 2 + 0.95, 0.5), second = (-pi / 2 + 0.6, 0.62)),
)
# The scene reaches beyond the figure, for a window of another shape.
const BEYOND = 600

# Where the camera is at the moment `t`: its two angles, the height that it sees, and the point in the middle. In the plots with axes, the data lie in these.
function camera(screen, t)
    width, tall = screen.size
    at((left, bottom, w, h), middle) = (tall * 4 / w, (width / 2 - left - w / 2) * 4 / w, middle + (tall / 2 - bottom - h / 2) * 4 / w)
    (a, ax, az), (b, bx, by) = at(screen.front, 0.6), at(screen.top, 0)
    space = max(2.9, 4.45 / (width / tall))
    front, top = (-pi / 2, 0, a, ax, -1, az), (-pi / 2, pi / 2, b, bx, by, 0)
    stops = (front, front, front, (screen.first..., space, 0, 0, 0.18), (screen.second..., space, 0, 0, 0.12), top, top)
    k = min(floor(Int, t), length(stops) - 2)
    return mix.(stops[k + 1], stops[k + 2], part(t, k, k + 1))
end

# The two angles of a camera, seen from the point that it looks at, and its directions to the right and up.
function directions(turn, tilt)
    back, right = Vec3d(cos(tilt) * cos(turn), cos(tilt) * sin(turn), sin(tilt)), Vec3d(-sin(turn), cos(turn), 0)
    return (; back, right, up = cross(back, right))
end

"A scene for plots in space, which reaches beyond the figure. An axis made before it lies behind its plots, and one made after it lies in front."
function space!(figure, screen, (turn, tilt, tall, middle...); ambient = 1, light = 0)
    width, height = screen.size .+ 2BEYOND
    lights = [AmbientLight(RGBf(ambient, ambient, ambient)), DirectionalLight(RGBf(light, light, light), Vec3f(-0.45679495, -0.6293204, -0.6287243), true)]
    ## The camera sees 10 degrees of the figure from bottom to top. The scene is taller than that.
    fov = 2atand(tand(5) * height / screen.size[2])
    (; scene) = LScene(figure; bbox = box(-BEYOND, -BEYOND, width, height), show_axis = false, scenekw = (; camera = scene -> cam3d!(scene; fov, center = false), clear = false, lights))
    (; back, up) = directions(turn, tilt)
    update_cam!(scene, middle .+ tall / 2 / tand(5) * back, Vec3d(middle), up)
    return scene
end

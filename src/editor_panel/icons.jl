# The drawings of the buttons: polygons, with points measured from the center of the button.

const Drawing = Vector{Vector{Point2f}}

# Lines through `points`, `width` points wide, as a polygon for each line.
function strokes(points...; width = 1.4)
    corners = Point2f[Point2f(point) for point in points]
    return Drawing(map(1:(length(corners) - 1)) do i
        a, b = corners[i], corners[i + 1]
        along = normalize(b - a) * width / 2
        across = Point2f(-along[2], along[1])
        [a - along + across, b + along + across, b + along - across, a - along - across]
    end)
end
circle(x, y, radius) = Drawing([[Point2f(x + radius * cos(t), y + radius * sin(t)) for t in range(0, 2pi; length = 17)[1:16]]])
ring(radius) = strokes((radius .* (cos(t), sin(t)) for t in range(0, 2pi; length = 17))...; width = 1.2)

const DOWN_ARROW = Drawing([[(-4.5, 4), (4.5, 4), (0, -4)]])
const SIDE_ARROW = Drawing([[(-4, 4.5), (-4, -4.5), (4, 0)]])
const CHECK_MARK = Drawing([[(-4, 0.6), (-3.2, 1.4), (-1, -1.8), (3.6, 4), (4.4, 3.3), (-1, -3.6)]])
const GRIP_DOTS = Drawing([[(x - 1, y - 1), (x + 1, y - 1), (x + 1, y + 1), (x - 1, y + 1)] for x in (-1.8, 1.8) for y in (-4, 0, 4)])

const UNDO_ICON = [strokes((6, -5), (6, 1.5), (-5.5, 1.5)); strokes((-2, 5), (-5.5, 1.5), (-2, -2))]
const REDO_ICON = [map(p -> Point2f(-p[1], p[2]), polygon) for polygon in UNDO_ICON]
const LAYERS_ICON = reduce(vcat, strokes((-6, y), (6, y)) for y in (4.5, 0, -4.5))
const AXES_ICON = [strokes((-5.5, 5.5), (-5.5, -5), (6, -5)); strokes((-3, -2), (4.5, 3.5))]
const MARKS_ICON = [strokes((-5, -2), (-5, 4.5), (5, 4.5), (5, -2), (-5, -2)); strokes((0, -2), (0, -6))]
const STYLE_ICON = [strokes((-6, 3), (6, 3)); circle(-2, 3, 2.3); strokes((-6, -3), (6, -3)); circle(2.4, -3, 2.3)]
const INSPECTOR_ICON = [ring(5); circle(0, 0, 1.6); strokes((4, 0), (7.5, 0)); strokes((-4, 0), (-7.5, 0)); strokes((0, 4), (0, 7.5)); strokes((0, -4), (0, -7.5))]
const CODE_ICON = [strokes((-2, 4.5), (-6.5, 0), (-2, -4.5)); strokes((2, 4.5), (6.5, 0), (2, -4.5))]

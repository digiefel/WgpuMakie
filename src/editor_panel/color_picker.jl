# A control that shows a color, and opens a color picker on a click:
#
#     ┌─────────────────────────┐
#     │ white         pure color│  the square: saturation from left to right, brightness from
#     │                         │  bottom to top
#     │ black              black│
#     ├─────────────────────────┤
#     │ red  green  blue    red │  the strip of the hues
#     ├─────────────────────────┤
#     │ transparent      opaque │  the strip of the opacity
#     └─────────────────────────┘

const PICKER_SQUARE = Vec2f(180, 120)
const PICKER_STRIP = 14
const PICKER_PADDING = 8
const PICKER_SIZE = PICKER_SQUARE .+ Vec2f(2PICKER_PADDING, 4PICKER_PADDING + 2PICKER_STRIP)

"""
A control that shows `color`, and opens a color picker on a click. While the user drags in the
picker, `picked` gets each new color.
"""
Makie.@Block ColorButton begin
    @attributes begin
        halign = :center
        valign = :center
        width = Makie.Auto()
        height = 20
        tellwidth = false
        tellheight = true
        alignmode = Makie.Inside()
        "The color that the control shows."
        color = RGBAf(0, 0, 0, 1)
        is_open = false
        "A function that returns the part of the scene that the window shows, where the picker has to fit."
        visible_area = Makie.automatic
        "The color that the user chose last."
        picked = RGBAf(0, 0, 0, 1)
    end
end

# Hue from 0 to 360, saturation, brightness and opacity from 0 to 1.
hsva(color::RGBAf) = (c = HSV(RGB(color)); Vec4f(c.h, c.s, c.v, color.alpha))
rgba(c::Vec4f) = (rgb = RGB(HSV(c[1], c[2], c[3])); RGBAf(rgb.r, rgb.g, rgb.b, c[4]))
same_color(a::RGBAf, b::RGBAf) = all(abs(getfield(a, f) - getfield(b, f)) < 0.003 for f in (:r, :g, :b, :alpha))

function Makie.initialize_block!(button::ColorButton)
    scene = button.blockscene
    bbox = button.layoutobservables.computedbbox
    is_open = button.is_open
    poly!(scene, lift(b -> rounded(Rect2f(minimum(b) .+ 0.5, max.(widths(b) .- 1, 0)), (3, 3, 3, 3)), scene, bbox);
        color = button.color, strokecolor = rgb(80, 86, 98), strokewidth = 1, inspectable = false)

    ## The chosen color. A gray has no hue, so the picker keeps the one from before.
    chosen = Observable(hsva(rgbaf(button.color[])))
    on(scene, button.color) do value
        color = rgbaf(value)
        same_color(rgba(chosen[]), color) || (chosen[] = hsva(color))
    end

    ## The picker opens below the control, or above it if the window ends before the picker does.
    picker = lift(scene, bbox, is_open) do bbox, _
        window = button.visible_area[] isa Makie.Automatic ? scene.viewport[] : button.visible_area[]()
        x = clamp(minimum(bbox)[1], minimum(window)[1], max(maximum(window)[1] - PICKER_SIZE[1] - 4, minimum(window)[1]))
        y = minimum(bbox)[2] - PICKER_SIZE[2] - 3
        y < minimum(window)[2] && maximum(bbox)[2] + PICKER_SIZE[2] < maximum(window)[2] && (y = maximum(bbox)[2] + 3)
        Rect2f(x, y, PICKER_SIZE...)
    end
    opacity(picker) = Rect2f(minimum(picker) .+ PICKER_PADDING, PICKER_SQUARE[1], PICKER_STRIP)
    hues(picker) = opacity(picker) + Vec2f(0, PICKER_STRIP + PICKER_PADDING)
    square(picker) = Rect2f(minimum(hues(picker)) .+ Vec2f(0, PICKER_STRIP + PICKER_PADDING), PICKER_SQUARE)

    function draw_picker!()
        ## A list and a picker are at z = 200, so they cover the other controls.
        raise!(plot, z) = (translate!(plot, 0, 0, z); plot)
        shows = (; visible = is_open, inspectable = false)
        raise!(poly!(scene, lift(p -> rounded(p, (5, 5, 5, 5)), scene, picker); color = PANEL_COLOR,
            strokecolor = rgb(60, 60, 60), strokewidth = 1, shows...), 200)
        function picture!(area, colors)
            ends(p, i) = (minimum(area(p))[i], maximum(area(p))[i])
            raise!(image!(scene, lift(p -> ends(p, 1), scene, picker), lift(p -> ends(p, 2), scene, picker), colors;
                interpolate = true, shows...), 205)
        end
        hue = lift(c -> c[1], scene, chosen; ignore_equal_values = true)
        picture!(square, lift(h -> [rgba(Vec4f(h, s, v, 1)) for s in range(0, 1; length = 24), v in range(0, 1; length = 24)], scene, hue))
        picture!(hues, [rgba(Vec4f(h, 1, 1, 1)) for h in range(0, 360; length = 61), _ in 1:2])
        opaque = lift(c -> RGBAf(rgba(c), 1), scene, chosen; ignore_equal_values = true)
        picture!(opacity, lift(color -> [mix(rgb(150, 150, 150), color, a) for a in range(0, 1; length = 24), _ in 1:2], scene, opaque))
        ## A ring in the square, and a bar in each strip, mark the chosen color.
        place = lift((p, c) -> minimum(square(p)) .+ Point2f(c[2], c[3]) .* PICKER_SQUARE, scene, picker, chosen)
        raise!(scatter!(scene, place; color = opaque, markersize = 11, strokecolor = :white, strokewidth = 1.5, shows...), 210)
        bar(area, share) = Rect2f(minimum(area) .+ Vec2f(share * PICKER_SQUARE[1] - 1.5, -2), Vec2f(3, PICKER_STRIP + 4))
        for bars in (lift((p, c) -> bar(hues(p), c[1] / 360), scene, picker, chosen), lift((p, c) -> bar(opacity(p), c[4]), scene, picker, chosen))
            raise!(poly!(scene, bars; color = :white, strokecolor = PANEL_COLOR, strokewidth = 1, shows...), 210)
        end
        return
    end
    drawn = Ref(false)
    on(scene, is_open) do open
        (open && !drawn[]) || return
        drawn[] = true
        draw_picker!()
    end

    ## An open picker takes each event before the controls under it do, as an open list does.
    held = Ref{Any}(nothing)      # the part of the picker that the user drags in
    function choose!(position)
        area = held[](picker[])::Rect2f
        x, y = clamp.((Point2f(position) .- minimum(area)) ./ widths(area), 0, 1)
        h, s, v, a = chosen[]
        color = held[] === square ? Vec4f(h, x, y, a) : held[] === hues ? Vec4f(360x, s, v, a) : Vec4f(h, s, v, x)
        color == chosen[] && return
        chosen[] = color
        set!(button.picked, rgba(color))
        return
    end
    ev = Makie.events(scene)
    on(scene, ev.mousebutton; priority = 80) do event
        is_open[] || return Consume(false)
        position = Point2f(ev.mouseposition[])
        if event.action == Mouse.release
            was_held = held[] !== nothing
            held[] = nothing
            return Consume(was_held)
        end
        if !(position in picker[])
            is_open[] = false
            return Consume(position in bbox[])
        end
        i = findfirst(area -> position in area(picker[]), (square, hues, opacity))
        i === nothing || (held[] = (square, hues, opacity)[i]; choose!(position))
        return Consume(true)
    end
    on(scene, ev.mouseposition; priority = 80) do position
        is_open[] || return Consume(false)
        held[] === nothing || choose!(position)
        return Consume(held[] !== nothing || Point2f(position) in picker[])
    end
    on(scene, ev.scroll; priority = 80) do _
        return Consume(is_open[])
    end
    on(scene, ev.keyboardbutton; priority = 80) do event
        (is_open[] && event.key in (Keyboard.escape, Keyboard.enter)) || return Consume(false)
        event.action == Keyboard.press && (is_open[] = false)
        return Consume(true)
    end
    on(scene, ev.mousebutton; priority = 60) do event
        (event.button == Mouse.left && event.action == Mouse.press && Point2f(ev.mouseposition[]) in bbox[]) || return Consume(false)
        is_open[] = true
        return Consume(true)
    end
    return button
end

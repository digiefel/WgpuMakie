# # Two changes that Makie needs
#
# To compile the parts of Makie that calculate the drawing area of an `Axis`, these two changes need to be upstreamed. Both make a
# calculation use one number type throughout. Until then, this file replaces the functions, and has to be loaded before the figure is made.
import Makie: make_finite, sceneareanode!
using Makie: AxisAspect, DataAspect, BBox, width, height, left, bottom, round_to_IRect2D

# The default was `fallback = 0`, an integer, so the result could have two types.
make_finite(v, fallback = zero(eltype(v))) = ifelse.(isfinite.(v), v, fallback)

function sceneareanode!(finalbbox, limits, aspect)
    area_obs = Observable(Rect2i(); ignore_equal_values = true)
    onany(finalbbox, limits, aspect; update = true) do bbox, limits, aspect
        w = width(bbox)
        h = height(bbox)
        as = w / h
        mw, mh = w, h

        if aspect isa AxisAspect
            aspect = aspect.aspect
        elseif aspect isa DataAspect
            aspect = limits.widths[1] / limits.widths[2]
        end

        if !isnothing(aspect)
            aspect = oftype(as, aspect) # The change: with `DataAspect`, it was a `Float64` and the rectangle `Float32`.
            if as >= aspect
                mw *= aspect / as # too wide
            else
                mh *= as / aspect # too high
            end
        end

        l = left(bbox) + 0.5f0 * (w - mw)
        b = bottom(bbox) + 0.5f0 * (h - mh)
        newbbox = BBox(l, l + mw, b, b + mh)
        if all(isfinite, (newbbox.widths..., newbbox.origin...))
            area_obs[] = round_to_IRect2D(newbbox)
        end
        return
    end
    return area_obs
end

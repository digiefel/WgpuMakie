# Colors are in Oklab: a lightness, and two numbers for the hue and how strong it is. Mixed there, the colors between two others look evenly spaced.
function swatch(hex)
    n = parse(UInt32, hex; base = 16)
    return swatch((n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255)
end
function swatch(r, g, b)
    linear(c) = c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)^2.4
    r, g, b = linear(r), linear(g), linear(b)
    l = cbrt(0.4122214708r + 0.5363325363g + 0.0514459929b)
    m = cbrt(0.2119034982r + 0.6806995451g + 0.1073969566b)
    s = cbrt(0.0883024619r + 0.2817188376g + 0.6299787005b)
    return Vec3f(0.2104542553l + 0.7936177850m - 0.0040720468s, 1.9779984951l - 2.4285922050m + 0.4505937099s, 0.0259040371l + 0.7827717662m - 0.8086757660s)
end
const WHITE = swatch("ffffff")
# The red, green and blue of a color, for the screen.
function shown((L, a, b))
    l, m, s = (L + 0.3963377774f0a + 0.2158037573f0b)^3, (L - 0.1055613458f0a - 0.0638541728f0b)^3, (L - 0.0894841775f0a - 1.2914855480f0b)^3
    screen(c) = (c = clamp(c, 0.0f0, 1.0f0); c <= 0.0031308f0 ? 12.92f0c : 1.055f0 * c^(1 / 2.4f0) - 0.055f0)
    return Vec3f(screen(4.0767416621f0l - 3.3077115913f0m + 0.2309699292f0s), screen(-1.2684380046f0l + 2.6097574011f0m - 0.3413193965f0s),
        screen(-0.0041960863f0l - 0.7034186147f0m + 1.7076147010f0s))
end

mix(a, b, t) = (1 - t) * a + t * b
mix(a::Vec3f, b::Vec3f, t) = (t = Float32(t); (1 - t) * a + t * b)
# Mix two colors that can lie opposite each other, such as blue and orange. Halfway they would be grey, so the strength of the color is kept.
function blend(a::Vec3f, b::Vec3f, t)
    c = mix(a, b, t)
    strength(c) = hypot(c[2], c[3])
    more = min(mix(strength(a), strength(b), Float32(t)) / (strength(c) + 1.0f-4), 2.5f0)
    return Vec3f(c[1], more * c[2], more * c[3])
end
# The color at `t`, from 0 to 1, along a row of colors.
function dye(colors, t)
    v = clamp(t, 0, 1) * (length(colors) - 1)
    i = min(floor(Int, v) + 1, length(colors) - 1)
    return mix(colors[i], colors[i + 1], v - i + 1)
end

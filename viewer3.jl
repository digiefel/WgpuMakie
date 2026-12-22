# A web viewer in Julia. It reads the messages that WgpuMakie sends to its viewer, keeps two figures, A and
# B, and draws the figure at any moment between them. The large arrays stay in the page and on the graphics
# card, which also computes the values between A and B. Julia reads the rest and says what to draw.

const V4 = NTuple{4, Float32}
const M4 = NTuple{16, Float32}

# ## Messages

mutable struct Reader
    at::Int
end
# The byte at the place `i` of the messages, which the page holds.
@inline byte(i) = ccall((:byte, "gpu"), Int32, (Int32,), i % Int32) % UInt8
@inline byte!(r) = (b = byte(r.at); r.at += 1; b)
@inline function big!(r, n)
    v = UInt64(0)
    for _ in 1:n
        v = v << 8 | byte!(r)
    end
    return v
end

# The number of bytes after the first byte `b` of a string or an array of bytes, or -1 for another value.
function text!(r, b)
    b & 0xe0 == 0xa0 && return Int(b & 0x1f)
    (b == 0xd9 || b == 0xc4) && return Int(big!(r, 1))
    (b == 0xda || b == 0xc5) && return Int(big!(r, 2))
    (b == 0xdb || b == 0xc6) && return Int(big!(r, 4))
    return -1
end
function list!(r)
    b = byte!(r)
    b & 0xf0 == 0x90 && return Int(b & 0x0f)
    b == 0xdc && return Int(big!(r, 2))
    b == 0xdd && return Int(big!(r, 4))
    return 0
end
function map!(r)
    b = byte!(r)
    b & 0xf0 == 0x80 && return Int(b & 0x0f)
    b == 0xde && return Int(big!(r, 2))
    b == 0xdf && return Int(big!(r, 4))
    return 0
end
function number!(r)
    b = byte!(r)
    b < 0x80 && return Float64(b)
    b >= 0xe0 && return Float64(reinterpret(Int8, b))
    b == 0xca && return Float64(reinterpret(Float32, UInt32(big!(r, 4))))
    b == 0xcb && return reinterpret(Float64, big!(r, 8))
    b == 0xc3 && return 1.0
    b == 0xcc && return Float64(big!(r, 1))
    b == 0xcd && return Float64(big!(r, 2))
    b == 0xce && return Float64(big!(r, 4))
    b == 0xcf && return Float64(big!(r, 8))
    b == 0xd0 && return Float64(big!(r, 1) % Int8)
    b == 0xd1 && return Float64(big!(r, 2) % Int16)
    b == 0xd2 && return Float64(big!(r, 4) % Int32)
    b == 0xd3 && return Float64(big!(r, 8) % Int64)
    return 0.0
end
id!(r) = (b = byte!(r); b < 0x80 ? UInt64(b) : b == 0xc0 ? UInt64(0) : big!(r, 1 << (b - 0xcc)))
function skip!(r)
    left = 1
    while left > 0
        left -= 1
        b = byte(r.at)
        if b & 0xf0 == 0x80 || b == 0xde || b == 0xdf
            left += 2 * map!(r)
        elseif b & 0xf0 == 0x90 || b == 0xdc || b == 0xdd
            left += list!(r)
        else
            byte!(r)
            n = text!(r, b)
            if n >= 0
                r.at += n
            elseif 0xca <= b <= 0xd3
                r.at += b == 0xca ? 4 : b == 0xcb ? 8 : 1 << ((b - 0xcc) & 0x03)
            end
        end
    end
end

# The place of a string in the message, compared with a name of the protocol.
struct Name
    first::Int
    count::Int
end
name!(r) = (n = text!(r, byte!(r)); name = Name(r.at, n); r.at += n; name)
function is(r, name::Name, text::String)
    name.count == ncodeunits(text) || return false
    for i in 1:name.count
        byte(name.first + i - 1) == codeunit(text, i) || return false
    end
    return true
end
# Call `f(name)` for each entry of a map. `f` returns whether it has read the value.
@inline function entries!(f, r)
    for _ in 1:map!(r)
        name = name!(r)
        f(name) || skip!(r)
    end
end
# Go to the value of the entry `text` of the map at `r.at`, and return whether there is one.
function find!(r, text)
    for _ in 1:map!(r)
        is(r, name!(r), text) && return true
        skip!(r)
    end
    return false
end
kind!(r) = (at = r.at; find!(r, "kind") || find!(r, "op"); name = name!(r); r.at = at; name)
op!(r) = (at = r.at; find!(r, "op"); name = name!(r); r.at = at; name)

function floats!(r, ::Val{N}) where {N}
    n = list!(r)
    out = ntuple(i -> i <= n ? Float32(number!(r)) : 0f0, Val(N))
    return out
end
# Where the bytes of an array are in the messages.
struct Place
    at::Int
    count::Int
end
const NOWHERE = Place(0, 0)
function buffer!(r)
    out = Ref(NOWHERE)
    entries!(r) do name
        is(r, name, "bytes") || return false
        n = text!(r, byte!(r))
        out[] = Place(r.at, n)
        r.at += n
        true
    end
    return out[]
end

# ## Figures


# An attribute of a plot: one value for all markers if `each` is empty, else `stride` numbers for each marker.
struct Value
    all::V4
    stride::Int
    each::Place
end
Value(all::V4) = Value(all, 0, NOWHERE)

function color!(r)
    out = Ref(Value((0f0, 0f0, 0f0, 1f0)))
    entries!(r) do name
        is(r, name, "rgba") && (out[] = Value(floats!(r, Val(4))); return true)
        is(r, name, "data") && (out[] = Value((0f0, 0f0, 0f0, 1f0), 4, buffer!(r)); return true)
        false
    end
    return out[]
end
function value!(r, default)
    start = r.at
    kind = kind!(r)
    find!(r, "value") || (r.at = start; skip!(r); return Value(default))
    if is(r, kind, "buffer")
        stride, each = Ref(0), Ref(NOWHERE)
        entries!(r) do name
            is(r, name, "stride") && (stride[] = Int(number!(r)); return true)
            is(r, name, "data") && (each[] = buffer!(r); return true)
            false
        end
        out = Value(default, stride[], each[])
    elseif is(r, kind, "scalar1")
        x = Float32(number!(r))
        out = Value((x, x, x, 1f0))
    else
        n = is(r, kind, "scalar2") ? 2 : is(r, kind, "scalar3") ? 3 : 4
        given = floats!(r, Val(4))
        out = Value(ntuple(k -> k <= n ? given[k] : k == 4 ? 1f0 : 0f0, Val(4)))
    end
    r.at = start
    skip!(r)
    return out
end


# `OUTLINED` are markers that Makie describes by curves, as letters are, with a stroke around them.
@enum Kind::UInt8 FLAT LINES MARKERS LETTERS OUTLINED OTHER

mutable struct Plot
    kind::Kind
    id::UInt64
    scene::UInt64
    space::UInt8        # the first letter of the space: d, p, r or c
    markerspace::UInt8
    visible::Bool
    model::M4
    depth_shift::Float32
    positions::Place
    faces::Place
    color::Value
    strokecolor::Value
    strokewidth::Float32
    width::Value        # of a line
    segments::Bool
    cap::UInt32
    size::Value         # of a marker or a letter, with its corner, its offset and its rotation
    corner::Value
    offset::Value
    rotation::Value
    uv::Value
    shape::UInt32
    scale::V4
    letters::Vector{UInt32}  # the first piece of the outline of each letter, and the number of its pieces
end
const BLACK, ZERO = Value((0f0, 0f0, 0f0, 1f0)), Value((0f0, 0f0, 0f0, 0f0))
Plot() = Plot(OTHER, 0, 0, 0x64, 0x64, true, ntuple(i -> 0f0, 16), 0, NOWHERE, NOWHERE, BLACK, BLACK, 0, Value((1f0, 0f0, 0f0, 0f0)), false, 0,
    ZERO, ZERO, ZERO, Value((0f0, 0f0, 0f0, 1f0)), ZERO, 0, (1f0, 1f0, 1f0, 0f0), UInt32[])

mutable struct SceneState
    id::UInt64
    parent::UInt64
    viewport::V4
    background::V4
    projectionview::M4
end

mutable struct Figure
    const plots::Vector{Plot}
    const scenes::Vector{SceneState}
end
Figure() = Figure(Plot[], SceneState[])

function plot!(figure, r)
    p = Plot()
    entries!(r) do name
        is(r, name, "id") && (p.id = id!(r); return true)
        is(r, name, "scene_id") && (p.scene = id!(r); return true)
        is(r, name, "space") && (p.space = byte(name!(r).first); return true)
        is(r, name, "markerspace") && (p.markerspace = byte(name!(r).first); return true)
        is(r, name, "visible") && (p.visible = number!(r) != 0; return true)
        is(r, name, "model") && (p.model = floats!(r, Val(16)); return true)
        is(r, name, "depth_shift") && (p.depth_shift = Float32(number!(r)); return true)
        is(r, name, "primitive") || return false
        kind = kind!(r)
        p.kind = is(r, kind, "mesh") ? FLAT : is(r, kind, "lines") ? LINES : is(r, kind, "scatter") ? MARKERS : is(r, kind, "text") ? LETTERS : OTHER
        primitive!(p, r)
        true
    end
    p.kind == OTHER && return nothing
    p.kind == MARKERS && p.shape == 3 && (p.kind = p.strokewidth > 0 ? OUTLINED : LETTERS)
    (p.kind == LETTERS || p.kind == OUTLINED) && letters!(p)
    for i in 1:length(figure.plots)
        figure.plots[i].id == p.id && (figure.plots[i] = p; return nothing)
    end
    push!(figure.plots, p)
    return nothing
end
function primitive!(p, r)
    entries!(r) do name
        is(r, name, "positions") && (p.positions = buffer!(r); return true)
        is(r, name, "faces") && (p.faces = buffer!(r); return true)
        is(r, name, "colors") && (p.color = color!(r); return true)
        is(r, name, "strokecolor") && (p.strokecolor = color!(r); return true)
        is(r, name, "strokewidth") && (p.strokewidth = Float32(number!(r)); return true)
        is(r, name, "linewidth") && (p.width = value!(r, p.width.all); return true)
        is(r, name, "is_segments") && (p.segments = number!(r) != 0; return true)
        is(r, name, "linecap") && (p.cap = UInt32(number!(r)); return true)
        is(r, name, "quad_scale") && (p.size = value!(r, p.size.all); return true)
        is(r, name, "quad_offset") && (p.corner = value!(r, p.corner.all); return true)
        is(r, name, "marker_offset") && (p.offset = value!(r, p.offset.all); return true)
        is(r, name, "rotation") && (p.rotation = value!(r, p.rotation.all); return true)
        is(r, name, "sdf_uv") && (p.uv = value!(r, p.uv.all); return true)
        is(r, name, "sdf_shape") && (p.shape = UInt32(number!(r)); return true)
        is(r, name, "f32c_scale") && (p.scale = floats!(r, Val(4)); return true)
        false
    end
end
function scene!(figure, r)
    zero4 = (0f0, 0f0, 0f0, 0f0)
    s = SceneState(0, 0, zero4, zero4, ntuple(i -> 0f0, 16))
    entries!(r) do name
        is(r, name, "id") && (s.id = id!(r); return true)
        is(r, name, "parent") && (s.parent = id!(r); return true)
        is(r, name, "viewport") && (s.viewport = floats!(r, Val(4)); return true)
        is(r, name, "background") && (s.background = floats!(r, Val(4)); return true)
        is(r, name, "camera") || return false
        entries!(r) do part
            is(r, part, "projectionview") || return false
            s.projectionview = floats!(r, Val(16))
            true
        end
        true
    end
    for i in 1:length(figure.scenes)
        figure.scenes[i].id == s.id && (figure.scenes[i] = s; return nothing)
    end
    push!(figure.scenes, s)
    return nothing
end
function message!(figure, r)
    op = op!(r)
    entries!(r) do name
        if is(r, name, "messages")
            for _ in 1:list!(r)
                message!(figure, r)
            end
            return true
        end
        is(r, name, "plot") && is(r, op, "upsert_plot") && (plot!(figure, r); return true)
        is(r, name, "scene") && is(r, op, "upsert_scene") && (scene!(figure, r); return true)
        is(r, name, "metrics") && is(r, op, "upload_glyph_atlas") && (outlines!(r); return true)
        false
    end
    return nothing
end

# ## The outlines of letters
#
# A font describes a letter by curves. The shader that draws letters takes them as pieces of one kind: parabolas,
# each with a start, a control point and an end, that go only up or only down.
#
#     curve of the font (cubic)          pieces
#          ___                             __ | __
#         /   \          cut at the       /   |   \      each side goes one way
#        |     |        highest point    |    |    |
#
# A point is in the square of its letter, from (0, 0) at the top left to (1, 1) at the bottom right.

const P2 = NTuple{2, Float32}
const PIECES = Float32[]           # six numbers for each piece
const PLACES = UInt64[]            # the place of each letter in WgpuMakie's atlas, which tells the letters apart
const RANGES = UInt32[]            # the first piece and the number of pieces of each letter

between(a::P2, b::P2, t) = mix(a, b, t)
function piece!(a::P2, c::P2, b::P2)
    a[2] == b[2] && return nothing  # a horizontal line changes nothing for the points beside the letter
    y = clamp(c[2], min(a[2], b[2]), max(a[2], b[2]))
    push!(PIECES, a[1]); push!(PIECES, a[2]); push!(PIECES, c[1]); push!(PIECES, y); push!(PIECES, b[1]); push!(PIECES, b[2])
    return nothing
end
line!(a::P2, b::P2) = piece!(a, between(a, b, 0.5f0), b)
# The part of a cubic curve from `s` to `t`, as a parabola with the same ends.
function part!(p, s::Float32, t::Float32)
    a, c, d, b = p
    point(u) = (v = 1 - u; ntuple(k -> v^3 * a[k] + 3v^2 * u * c[k] + 3v * u^2 * d[k] + u^3 * b[k], Val(2)))
    slope(u) = (v = 1 - u; ntuple(k -> 3v^2 * (c[k] - a[k]) + 6v * u * (d[k] - c[k]) + 3u^2 * (b[k] - d[k]), Val(2)))
    from, to, h = point(s), point(t), (t - s) / 4
    out, into = slope(s), slope(t)
    piece!(from, ntuple(k -> (from[k] + to[k]) / 2 + h * (out[k] - into[k]), Val(2)), to)
end
function cubic!(a::P2, c::P2, d::P2, b::P2)
    a == c && d == b && return line!(a, b)
    # Where the curve turns between up and down: the slope in y is u t² + 2 v t + w.
    w = c[2] - a[2]; v = d[2] - c[2] - w; u = b[2] - d[2] - (d[2] - c[2]) - v
    t1, t2 = 2f0, 2f0
    root = v^2 - u * w
    if abs(u) < 1f-7
        v != 0 && (t1 = -w / 2v)
    elseif root > 0
        t1 = (-v - sqrt(root)) / u; t2 = (-v + sqrt(root)) / u
        t1 > t2 && ((t1, t2) = (t2, t1))
    end
    at = 0f0
    for stop in (t1, t2, 1f0)
        at < stop <= 1 || continue
        n = stop - at > 0.6f0 ? 3 : 2
        for i in 1:n
            part!((a, c, d, b), at + (stop - at) * Float32(i - 1) / n, at + (stop - at) * Float32(i) / n)
        end
        at = stop
    end
    return nothing
end
function outline!(r)
    here, start = Ref((0f0, 0f0)), Ref((0f0, 0f0))
    for _ in 1:list!(r)
        kind = kind!(r)
        to, c, d = Ref((0f0, 0f0)), Ref((0f0, 0f0)), Ref((0f0, 0f0))
        entries!(r) do name
            is(r, name, "to") && (to[] = floats!(r, Val(2)); return true)
            (is(r, name, "control1") || is(r, name, "control")) && (c[] = floats!(r, Val(2)); return true)
            is(r, name, "control2") && (d[] = floats!(r, Val(2)); return true)
            false
        end
        if is(r, kind, "move")
            line!(here[], start[]); start[] = to[]
        elseif is(r, kind, "line")
            line!(here[], to[])
        elseif is(r, kind, "quadratic")
            cubic!(here[], between(here[], c[], 2 / 3f0), between(to[], c[], 2 / 3f0), to[])
        elseif is(r, kind, "cubic")
            cubic!(here[], c[], d[], to[])
        end
        is(r, kind, "close") || (here[] = to[])
    end
    line!(here[], start[])
    return nothing
end
place(x::Float32, y::Float32) = UInt64(reinterpret(UInt32, x)) << 32 | reinterpret(UInt32, y)
function outlines!(r)
    for _ in 1:list!(r)
        first = length(PIECES) ÷ 6
        uv = Ref((0f0, 0f0, 0f0, 0f0))
        entries!(r) do name
            is(r, name, "uv_rect") && (uv[] = floats!(r, Val(4)); return true)
            is(r, name, "outline") && (outline!(r); return true)
            false
        end
        # Both figures use one atlas, so the same place is the same letter.
        place(uv[][1], uv[][2]) in PLACES && (resize!(PIECES, 6first); continue)
        push!(PLACES, place(uv[][1], uv[][2]))
        push!(RANGES, UInt32(first)); push!(RANGES, UInt32(length(PIECES) ÷ 6 - first))
    end
end
word_at(at) = UInt32(byte(at)) | UInt32(byte(at + 1)) << 8 | UInt32(byte(at + 2)) << 16 | UInt32(byte(at + 3)) << 24
# Find the outline of each letter of `p`.
function letters!(p)
    for i in 0:(p.positions.count ÷ 12 - 1)
        key = p.uv.stride == 0 ? place(p.uv.all[1], p.uv.all[2]) : UInt64(word_at(p.uv.each.at + 16i)) << 32 | word_at(p.uv.each.at + 16i + 4)
        first, count = 0x00000000, 0x00000000
        for k in length(PLACES):-1:1
            PLACES[k] == key && (first = RANGES[2k - 1]; count = RANGES[2k]; break)
        end
        push!(p.letters, first); push!(p.letters, count)
    end
end

# ## What the page calls

const FIGURES = [Figure(), Figure()]

"Read the bytes of the page from `from` up to `to` as the messages of figure `which`, 1 or 2."
function receive(which::Int32, from::Int32, to::Int32)
    figure = FIGURES[which]
    r = Reader(from)
    while r.at + 4 <= to
        r.at += 4  # the length of the message
        message!(figure, r)
    end
    which == 2 && pair!()
    return Int32(length(figure.plots))
end

# ## Between two figures

mix(a::Float32, b::Float32, t) = a + (b - a) * t
@inline mix(a::NTuple{N, Float32}, b::NTuple{N, Float32}, t) where {N} = ntuple(k -> mix(a[k], b[k], t), Val(N))
# Slow at both ends.
ease(t) = t < 0.5f0 ? 4t^3 : 1 - (2 - 2t)^3 / 2

# ### Letters and ticks
#
# Two texts share letters, and two axes share ticks, although the texts and axes differ. So these plots move part
# by part, a part being a letter or an end of a line segment:
#
#     Free  pendulum      "Free" fades out
#       |   ||||||||      "pendulum" moves to its new place
#     Damped pendulum     "Damped" fades in
#
# A tick stays at its value: while the limits of an axis change, the ticks, their grid lines and their labels move
# with the data.

# A part in one of the figures.
struct Side
    anchor::V4    # where the text or the end of the segment is
    color::V4
    offset::V4
    size::V4      # and the corner
    rotation::V4
end
mutable struct Part
    a::Side
    b::Side
    letter::NTuple{2, UInt32}
    dim::Int      # 1 if the part belongs to a value on the x axis, 2 on the y axis, and else 0
    fade::Int     # as in `Pair`
end

float_at(at) = reinterpret(Float32, word_at(at))
function value_of(v::Value, i)
    v.stride == 0 && return v.all
    at = v.each.at + 4 * v.stride * (i - 1)
    return ntuple(k -> k <= v.stride ? float_at(at + 4 * (k - 1)) : k == 4 ? 1f0 : 0f0, Val(4))
end
function side(p::Plot, i)
    size, corner = value_of(p.size, i), value_of(p.corner, i)
    return Side(value_of(points(p), i), value_of(p.color, i), value_of(p.offset, i), (size[1], size[2], corner[1], corner[2]), value_of(p.rotation, i))
end
at_anchor(s::Side, anchor) = Side(anchor, s.color, s.offset, s.size, s.rotation)

# The scene that shows the data of the axis whose ticks and labels are in the scene `scene`, or 0.
function data_scene(figure, scene)
    for i in 1:length(figure.scenes)
        figure.scenes[i].parent == figure.scenes[scene].id && scene != 1 && return i
    end
    return 0
end
low(s::SceneState, dim) = s.viewport[dim]
high(s::SceneState, dim) = s.viewport[dim] + s.viewport[dim + 2]
# From a place in the figure to the value at that place on an axis, and back.
value_at(s::SceneState, dim, x) = (2 * (x - s.viewport[dim]) / s.viewport[dim + 2] - 1 - s.projectionview[12 + dim]) / s.projectionview[5dim - 4]
place_of(s::SceneState, dim, v) = s.viewport[dim] + s.viewport[dim + 2] * (s.projectionview[5dim - 4] * v + s.projectionview[12 + dim] + 1) / 2

# The dimension of the values that `p` marks, or 0 if it marks none. Ticks, grid lines and tick labels have one
# coordinate in common with the side of the axis, and differ in the other.
# TODO: WgpuMakie could say this in its message about the axis.
function marked(p::Plot, s::SceneState)
    n = p.positions.count ÷ 12
    n < 2 && return 0
    first, last = value_of(points(p), 1), value_of(points(p), n)
    if p.kind == LINES
        next = value_of(points(p), 2)
        dim = first[1] == next[1] ? 1 : first[2] == next[2] ? 2 : 0
        # One line at the edge is the frame.
        dim != 0 && n == 2 && (abs(first[dim] - low(s, dim)) < 1 || abs(first[dim] - high(s, dim)) < 1) && return 0
        return dim
    end
    first[2] == last[2] && first[1] != last[1] && !(low(s, 2) < first[2] < high(s, 2)) && return 1
    first[1] == last[1] && first[2] != last[2] && !(low(s, 1) < first[1] < high(s, 1)) && return 2
    return 0
end
# The groups of a plot that move together: a text, or the two ends of a segment. Returns the first of each group,
# and one after the last.
function starts(p::Plot)
    n = p.positions.count ÷ 12
    out = Int[]
    for i in 1:n
        if p.kind == LINES
            isodd(i) && push!(out, i)
        elseif i == 1 || value_of(points(p), i) != value_of(points(p), i - 1)
            push!(out, i)
        end
    end
    push!(out, n + 1)
    return out
end
letter(p::Plot, i) = p.kind == LETTERS ? (p.letters[2i - 1], p.letters[2i]) : (0x00000000, 0x00000000)

# How far a letter moves within its text.
function shift(a::Side, b::Side)
    return ntuple(k -> b.offset[k] - a.offset[k], Val(4))
end
moved_by(s::Side, anchor, by) = Side(anchor, s.color, ntuple(k -> s.offset[k] + by[k], Val(4)), s.size, s.rotation)

# Match the letters `i1:i2` of `a` with the letters `j1:j2` of `b`: the longest piece that both have, then the
# same on each side of it. Of two pieces of the same length, take the one that moves less. A piece shorter than
# `least` letters would look like letters flying around. `by` is how far the matched piece beside these letters moves.
# `from` and `to` are where the two texts are.
function letters_between!(parts, a, i1, i2, b, j1, j2, dim, least, by, from, to)
    best, bi, bj, far = 0, 0, 0, 0f0
    for i in i1:i2, j in j1:j2
        n = 0
        while i + n <= i2 && j + n <= j2 && letter(a, i + n) == letter(b, j + n)
            n += 1
        end
        n >= max(best, 1) || continue
        d = shift(side(a, i), side(b, j))
        away = abs(d[1]) + abs(d[2])
        (n > best || away < far) && ((best, bi, bj, far) = (n, i, j, away))
    end
    if best < least
        # A letter that only one text has moves with the letters beside it, so the words keep their distance.
        for i in i1:i2
            s = side(a, i); push!(parts, Part(s, moved_by(s, to, by), letter(a, i), dim, -1))
        end
        for j in j1:j2
            s = side(b, j); push!(parts, Part(moved_by(s, from, map(-, by)), s, letter(b, j), dim, 1))
        end
        return nothing
    end
    for k in 0:(best - 1)
        push!(parts, Part(side(a, bi + k), side(b, bj + k), letter(a, bi + k), dim, 0))
    end
    letters_between!(parts, a, i1, bi - 1, b, j1, bj - 1, dim, least, shift(side(a, bi), side(b, bj)), from, to)
    letters_between!(parts, a, bi + best, i2, b, bj + best, j2, dim, least, shift(side(a, bi + best - 1), side(b, bj + best - 1)), from, to)
    return nothing
end
function alone!(parts, p, range, dim, fade)
    for i in range
        s = side(p, i); push!(parts, Part(s, s, letter(p, i), dim, fade))
    end
end

function parts(a::Plot, b::Plot, sa::Union{SceneState, Nothing}, sb::Union{SceneState, Nothing})
    out = Part[]
    dim = 0
    if sa !== nothing && sb !== nothing
        dim = marked(a, sa)
        dim == marked(b, sb) || (dim = 0)
    end
    a.kind == LINES && dim == 0 && return out
    from, to = starts(a), starts(b)
    if dim == 0
        # Texts, by their order.
        for k in 1:max(length(from), length(to)) - 1
            if k < length(from) && k < length(to)
                fixed!(out, a, from[k], from[k + 1] - 1, b, to[k], to[k + 1] - 1)
            elseif k < length(from)
                alone!(out, a, from[k]:(from[k + 1] - 1), 0, -1)
            else
                alone!(out, b, to[k]:(to[k + 1] - 1), 0, 1)
            end
        end
        return out
    end
    # Ticks, by their values.
    used = fill(false, length(to))
    near = 1f-3 * abs(value_at(sa, dim, high(sa, dim)) - value_at(sa, dim, low(sa, dim)))
    for k in 1:(length(from) - 1)
        v, same = value_at(sa, dim, side(a, from[k]).anchor[dim]), 0
        for j in 1:(length(to) - 1)
            abs(value_at(sb, dim, side(b, to[j]).anchor[dim]) - v) < near && (same = j)
        end
        if same == 0
            alone!(out, a, from[k]:(from[k + 1] - 1), dim, -1)
        else
            used[same] = true
            if a.kind == LINES
                for i in 0:1
                    push!(out, Part(side(a, from[k] + i), side(b, to[same] + i), letter(a, 1), dim, 0))
                end
            else
                letters_between!(out, a, from[k], from[k + 1] - 1, b, to[same], to[same + 1] - 1, dim, 1, (0f0, 0f0, 0f0, 0f0), side(a, from[k]).anchor, side(b, to[same]).anchor)
            end
        end
    end
    for j in 1:(length(to) - 1)
        used[j] || alone!(out, b, to[j]:(to[j + 1] - 1), dim, 1)
    end
    return out
end
# Two texts that stand for each other: their common words move.
fixed!(out, a, i1, i2, b, j1, j2) = letters_between!(out, a, i1, i2, b, j1, j2, 0, min(3, i2 - i1 + 1, j2 - j1 + 1), (0f0, 0f0, 0f0, 0f0), side(a, i1).anchor, side(b, j1).anchor)

# Where the anchor of a part is at the moment `t`, and how much of its colour it keeps.
function moved(p::Part, sa::SceneState, sb::SceneState, now::SceneState, t)
    alpha = p.fade == 0 ? 1f0 : p.fade < 0 ? max(1 - 2t, 0f0) : max(2t - 1, 0f0)
    p.dim == 0 && return mix(p.a.anchor, p.b.anchor, t), alpha
    d, c = p.dim, 3 - p.dim
    from, s = p.fade > 0 ? (sb, p.b) : (sa, p.a)
    along = place_of(now, d, value_at(from, d, s.anchor[d]))
    across = s.anchor[c]
    if p.fade == 0
        across = mix(p.a.anchor[c], p.b.anchor[c], t)
        t == 1 && (along = p.b.anchor[d])
    elseif 2across < low(from, c) + high(from, c)
        across += low(now, c) - low(from, c)
    else
        across += high(now, c) - high(from, c)
    end
    outside = max(low(now, d) - along, along - high(now, d), 0f0)
    alpha *= max(1 - outside / 8, 0f0)
    return (d == 1 ? (along, across, s.anchor[3], 1f0) : (across, along, s.anchor[3], 1f0)), alpha
end

# A plot of figure A and the plot of figure B that it becomes. If a plot has no such partner, it is both `a`
# and `b`, and `fade` says whether it disappears (-1) or appears (1).
struct Pair
    a::Plot
    b::Plot
    scene::Int
    fade::Int
    parts::Vector{Part}  # if not empty, the plot is drawn from these
end
Pair(a, b, scene, fade) = Pair(a, b, scene, fade, Part[])
const PAIRS = Pair[]

function scene_index(figure, id)
    for i in 1:length(figure.scenes)
        figure.scenes[i].id == id && return i
    end
    return 1
end
# Whether the values of `a` can move to those of `b`.
function alike(a::Plot, b::Plot)
    a.kind == b.kind && a.positions.count == b.positions.count && a.faces.count == b.faces.count && a.space == b.space &&
        a.markerspace == b.markerspace && a.segments == b.segments && a.shape == b.shape || return false
    length(a.letters) == length(b.letters) || return false
    for i in 1:length(a.letters)
        a.letters[i] == b.letters[i] || return false
    end
    return true
end
# Whether to move the plot part by part. Julia computes the parts, so they must be few.
by_parts(p::Plot) = (p.kind == LETTERS || p.kind == LINES && p.segments && p.width.stride == 0) && p.color.stride in (0, 4) && 0 < p.positions.count ÷ 12 <= 2000
# Pair the plots of the two figures by their order: the third line of a scene in A with the third line there in B.
function pair!()
    A, B = FIGURES[1], FIGURES[2]
    empty!(PAIRS)
    used = fill(false, length(B.plots))
    for a in A.plots
        scene, nth = scene_index(A, a.scene), 0
        for other in A.plots
            other.kind == a.kind && other.scene == a.scene && (nth += 1)
            other.id == a.id && break
        end
        found = 0
        for i in 1:length(B.plots)
            b = B.plots[i]
            b.kind == a.kind && scene_index(B, b.scene) == scene || continue
            nth -= 1
            nth == 0 && (found = i; break)
        end
        found != 0 && (used[found] = true)
        if found != 0 && a.visible && B.plots[found].visible && by_parts(a) && by_parts(B.plots[found])
            b = B.plots[found]
            i = data_scene(A, scene)
            same = i != 0 && data_scene(B, scene) == i
            list = parts(a, b, same ? A.scenes[i] : nothing, same ? B.scenes[i] : nothing)
            isempty(list) || (push!(PAIRS, Pair(a, b, scene, 0, list)); continue)
        end
        if found != 0 && alike(a, B.plots[found]) && a.visible == B.plots[found].visible
            a.visible && push!(PAIRS, Pair(a, B.plots[found], scene, 0))
        else
            a.visible && push!(PAIRS, Pair(a, a, scene, -1))
            found != 0 && B.plots[found].visible && push!(PAIRS, Pair(B.plots[found], B.plots[found], scene, 1))
        end
    end
    for i in 1:length(B.plots)
        b = B.plots[i]
        used[i] || !b.visible || push!(PAIRS, Pair(b, b, scene_index(B, b.scene), 1))
    end
    # The farthest first. Plots at the same depth keep their order.
    for i in 2:length(PAIRS)
        k = i
        while k > 1 && depth(PAIRS[k]) > depth(PAIRS[k - 1])
            PAIRS[k], PAIRS[k - 1] = PAIRS[k - 1], PAIRS[k]
            k -= 1
        end
    end
end
function depth(p::Pair)
    matrix = mul(space_matrix(p.a.space, FIGURES[1].scenes[p.scene]), p.a.model)
    return matrix[15] / 2 + p.a.depth_shift
end

const BYTES = UInt8[]
# Give the page the bytes of a buffer of the plot `plot`. The buffers of a plot, by number: 0 the uniforms,
# 1 the positions, 2 the colours, 3 the width of a line or the box of a marker or a letter, 4 the letters.
send(plot, slot, bytes) = ccall((:write, "gpu"), Cvoid, (Int32, Int32, Vector{UInt8}), plot, slot, bytes)

# Have the graphics card compute an attribute between `a` and `b`. It takes `width` numbers of each of the
# `count` values, and writes them into every `to` numbers of the buffer `slot`, from the number `first` on.
function blend(plot, slot, first, width, to, a::Value, b::Value, count, t)
    resize!(BYTES, 64)
    w = Words(BYTES, 1)
    word!(w, a.all); word!(w, b.all)
    for x in (a.stride, b.stride, width, to, first, count)
        word!(w, UInt32(x))
    end
    word!(w, Float32(t)); word!(w, 0f0)
    ccall((:blend, "gpu"), Cvoid, (Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Vector{UInt8}), plot, slot, first,
        a.each.at, a.stride == 0 ? 0 : a.each.count, b.each.at, b.stride == 0 ? 0 : b.each.count, 4 * to * count, count, BYTES)
end
varies(a::Value, b::Value) = a.stride != 0 || b.stride != 0
points(p::Plot) = Value((0f0, 0f0, 0f0, 1f0), 3, p.positions)

# ## Matrices, stored by columns

const IDENTITY = ntuple(i -> i % 5 == 1 ? 1f0 : 0f0, 16)
mul(a::M4, b::M4) = ntuple(k -> (c = (k - 1) ÷ 4; l = (k - 1) % 4; a[l + 1] * b[4c + 1] + a[l + 5] * b[4c + 2] + a[l + 9] * b[4c + 3] + a[l + 13] * b[4c + 4]), Val(16))
function space_matrix(space, scene)
    space == UInt8('d') && return scene.projectionview
    space == UInt8('r') && return (2f0, 0f0, 0f0, 0f0, 0f0, 2f0, 0f0, 0f0, 0f0, 0f0, 1f0, 0f0, -1f0, -1f0, 0f0, 1f0)
    space == UInt8('p') && return (2 / max(scene.viewport[3], 1), 0f0, 0f0, 0f0, 0f0, 2 / max(scene.viewport[4], 1), 0f0, 0f0, 0f0, 0f0, -1f-4, 0f0, -1f0, -1f0, 0f0, 1f0)
    return IDENTITY
end
# The inverse, by Gauss-Jordan elimination.
function inverse(m::M4)
    a = zeros(Float64, 4, 8)
    for c in 1:4, l in 1:4
        a[l, c] = m[4c - 4 + l]; a[l, c + 4] = l == c
    end
    for c in 1:4
        best = c
        for l in c:4
            abs(a[l, c]) > abs(a[best, c]) && (best = l)
        end
        for k in 1:8
            a[c, k], a[best, k] = a[best, k], a[c, k]
        end
        d = a[c, c]
        for k in 1:8
            a[c, k] /= d
        end
        for l in 1:4
            l == c && continue
            f = a[l, c]
            for k in 1:8
                a[l, k] -= f * a[c, k]
            end
        end
    end
    return ntuple(k -> Float32(a[(k - 1) % 4 + 1, (k - 1) ÷ 4 + 5]), Val(16))
end

mutable struct Words
    const bytes::Vector{UInt8}
    at::Int
end
function word!(w, x::UInt32)
    for j in 0:3
        w.bytes[w.at + j] = (x >> 8j) % UInt8
    end
    w.at += 4
end
word!(w, x::Float32) = word!(w, reinterpret(UInt32, x))
word!(w, x::Bool) = word!(w, UInt32(x))
function word!(w, x::NTuple{N, Float32}) where {N}
    for v in x
        word!(w, v)
    end
end

# The uniforms, which are the same for each shader.
function uniforms!(bytes, p::Pair, scene, viewport, t, px)
    resize!(bytes, 208)
    w = Words(bytes, 1)
    a, b = p.a, p.b
    marker = space_matrix(a.markerspace, scene)
    data = mul(space_matrix(a.space, scene), mix(a.model, b.model, t))
    if a.kind == FLAT || a.kind == LINES
        word!(w, data); word!(w, IDENTITY)
    else
        word!(w, marker); word!(w, mul(inverse(marker), data))
    end
    word!(w, mix(a.strokecolor.all, b.strokecolor.all, t))
    word!(w, viewport)
    word!(w, (a.scale[1], a.scale[2], a.scale[3], p.fade == 0 ? 1f0 : p.fade > 0 ? t : 1 - t))
    word!(w, px); word!(w, mix(a.strokewidth, b.strokewidth, t)); word!(w, a.cap); word!(w, a.segments)
    word!(w, (0f0, 0f0, 0f0, 0f0))
    return nothing
end

function scene_at(i, t)
    s, e = FIGURES[1].scenes[i], FIGURES[2].scenes[i]
    return SceneState(s.id, s.parent, mix(s.viewport, e.viewport, t), s.background, mix(s.projectionview, e.projectionview, t))
end
# The buffers of a plot that is drawn from its parts.
function send_parts(plot, p::Pair, t)
    n = length(p.parts)
    i = max(data_scene(FIGURES[1], p.scene), 1)
    sa, sb, now = FIGURES[1].scenes[i], FIGURES[2].scenes[i], scene_at(i, t)
    resize!(BYTES, 16n); w = Words(BYTES, 1)
    for part in p.parts
        word!(w, moved(part, sa, sb, now, t)[1])
    end
    send(plot, Int32(1), BYTES); w.at = 1
    for part in p.parts
        c, alpha = mix(part.a.color, part.b.color, t), moved(part, sa, sb, now, t)[2]
        word!(w, (c[1], c[2], c[3], c[4] * alpha))
    end
    send(plot, Int32(2), BYTES)
    p.a.kind == LETTERS || return nothing
    resize!(BYTES, 48n); w.at = 1
    for part in p.parts
        word!(w, mix(part.a.size, part.b.size, t)); word!(w, mix(part.a.offset, part.b.offset, t)); word!(w, mix(part.a.rotation, part.b.rotation, t))
    end
    send(plot, Int32(3), BYTES)
    return nothing
end

"""
Draw the figure at the moment `time`, from 0 (figure A) to 1 (figure B). `px` is the pixels of the screen in a
point, and `height` the height of the picture in points.
"""
function draw(time::Float32, px::Float32, height::Float32)
    A, B = FIGURES[1], FIGURES[2]
    t = ease(clamp(time, 0f0, 1f0))
    c = mix(A.scenes[1].background, B.scenes[1].background, t)
    whole(x, n) = Int32(round(n * x))
    ccall((:start, "gpu"), Cvoid, (Int32, Int32, Int32), whole(c[1], 255), whole(c[2], 255), whole(c[3], 255))
    for i in 1:length(PAIRS)
        a, b, plot = PAIRS[i].a, PAIRS[i].b, Int32(i)
        n = a.positions.count ÷ 12
        if !isempty(PAIRS[i].parts)
            send_parts(plot, PAIRS[i], t)
            a.kind == LINES && blend(plot, 3, 0, 1, 1, a.width, b.width, 1, t)
            continue
        end
        n == 0 && continue
        blend(plot, 1, 0, 3, 4, points(a), points(b), n, t)
        blend(plot, 2, 0, 4, 4, a.color, b.color, varies(a.color, b.color) ? n : 1, t)
        if a.kind == LINES
            blend(plot, 3, 0, 1, 1, a.width, b.width, varies(a.width, b.width) ? n : 1, t)
        elseif a.kind != FLAT
            each = varies(a.size, b.size) || varies(a.corner, b.corner) || varies(a.offset, b.offset) || varies(a.rotation, b.rotation)
            m = each ? n : 1
            blend(plot, 3, 0, 2, 12, a.size, b.size, m, t)
            blend(plot, 3, 2, 2, 12, a.corner, b.corner, m, t)
            blend(plot, 3, 4, 3, 12, a.offset, b.offset, m, t)
            blend(plot, 3, 8, 4, 12, a.rotation, b.rotation, m, t)
        end
    end
    for i in 1:length(PAIRS)
        p, plot = PAIRS[i], Int32(i)
        a = p.a
        n = isempty(p.parts) ? a.positions.count ÷ 12 : length(p.parts)
        n == 0 && continue
        scene = scene_at(p.scene, t)
        x, y, w, h = scene.viewport
        viewport = (px * x, px * (height - y - h), px * w, px * h)
        uniforms!(BYTES, p, scene, viewport, t, px); send(plot, Int32(0), BYTES)
        count = a.kind == FLAT ? a.faces.count ÷ 4 : a.kind == LINES ? (a.segments ? n ÷ 2 : n - 1) : n
        count > 0 && ccall((:draw, "gpu"), Cvoid, (Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32), plot, Int32(a.kind), a.shape, count, a.faces.at,
            whole(viewport[1], 64), whole(viewport[2], 64), whole(viewport[3], 64), whole(viewport[4], 64))
    end
    ccall((:finish, "gpu"), Cvoid, ())
    return nothing
end

# Give the page the outlines, and the letters of each plot. Called once, after the figures.
function send_letters()
    words = Words(BYTES, 1)
    resize!(BYTES, max(4length(PIECES), 24))
    for x in PIECES
        word!(words, x)
    end
    send(Int32(0), Int32(1), BYTES)
    for i in 1:length(PAIRS)
        letters = isempty(PAIRS[i].parts) ? PAIRS[i].a.letters : UInt32[p.letter[k] for p in PAIRS[i].parts for k in 1:2]
        isempty(letters) && continue
        resize!(BYTES, 4length(letters)); words.at = 1
        for x in letters
            word!(words, x)
        end
        send(Int32(i), Int32(4), BYTES)
    end
    return Int32(length(PIECES) ÷ 6)
end

const ENTRIES = [(receive, (Int32, Int32, Int32)), (send_letters, ()), (draw, (Float32, Float32, Float32))]

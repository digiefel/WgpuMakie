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
const CONTOURS = Float32[]         # the same pieces with the horizontal ones too, so that each contour is closed
const OUTLINES = Int[]             # the first piece of each letter in `CONTOURS`, counted from 0
const PLACES = UInt64[]            # the place of each letter in WgpuMakie's atlas, which tells the letters apart
const RANGES = UInt32[]            # the first piece and the number of pieces of each letter

between(a::P2, b::P2, t) = mix(a, b, t)
function piece!(a::P2, c::P2, b::P2)
    a == b && return nothing
    y = clamp(c[2], min(a[2], b[2]), max(a[2], b[2]))
    six!(CONTOURS, a, (c[1], y), b)
    # A horizontal line changes nothing for the points beside the letter.
    a[2] == b[2] || six!(PIECES, a, (c[1], y), b)
    return nothing
end
function six!(list, a::P2, c::P2, b::P2)
    push!(list, a[1]); push!(list, a[2]); push!(list, c[1]); push!(list, c[2]); push!(list, b[1]); push!(list, b[2])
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
        first, full = length(PIECES) ÷ 6, length(CONTOURS)
        uv = Ref((0f0, 0f0, 0f0, 0f0))
        entries!(r) do name
            is(r, name, "uv_rect") && (uv[] = floats!(r, Val(4)); return true)
            is(r, name, "outline") && (outline!(r); return true)
            false
        end
        # Both figures use one atlas, so the same place is the same letter.
        if place(uv[][1], uv[][2]) in PLACES
            resize!(PIECES, 6first); resize!(CONTOURS, full)
            continue
        end
        push!(OUTLINES, full ÷ 6)
        push!(PLACES, place(uv[][1], uv[][2]))
        push!(RANGES, UInt32(first)); push!(RANGES, UInt32(length(PIECES) ÷ 6 - first))
    end
end
word_at(at) = UInt32(byte(at)) | UInt32(byte(at + 1)) << 8 | UInt32(byte(at + 2)) << 16 | UInt32(byte(at + 3)) << 24
letter_key(p, i) = p.uv.stride == 0 ? place(p.uv.all[1], p.uv.all[2]) : UInt64(word_at(p.uv.each.at + 16 * (i - 1))) << 32 | word_at(p.uv.each.at + 16 * (i - 1) + 4)
# Find the outline of each letter of `p`.
function letters!(p)
    for i in 0:(p.positions.count ÷ 12 - 1)
        key = letter_key(p, i + 1)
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
# Two axes share ticks, although the axes differ. So a text or a tick changes by itself, as one or more parts:
#
#     tick of both figures           moves with its value, while the limits of the axis change
#     tick of one figure             shrinks into the axis, or grows out of it, and so does its label
#     text that both figures have    its letters move
#     text that changes              melts into the new one, or is erased while the new one is written
#
# A part in one of the figures: where the text or the end of the segment is, and its colour.
struct Side
    anchor::V4
    color::V4
end
mutable struct Part
    a::Side
    b::Side
    dim::Int            # 1 if the part belongs to a value on the x axis, 2 on the y axis, and else 0
    fade::Int           # as in `Pair`
    root::Float32       # for the end of a segment that shrinks: where on the axis it goes
    letter::NTuple{2, UInt32}       # the first piece of a letter's outline and the number of pieces
    from::NTuple{12, Float32}       # the box of a letter in both figures: size, corner, offset, 0, rotation
    to::NTuple{12, Float32}
end
const NO_BOX = ntuple(_ -> 0f0, Val(12))
tick(a, b, dim, fade, root) = Part(a, b, dim, fade, root, (0x00000000, 0x00000000), NO_BOX, NO_BOX)
function letter_box(p::Plot, i)
    s, c, o, q = value_of(p.size, i), value_of(p.corner, i), value_of(p.offset, i), value_of(p.rotation, i)
    return (s[1], s[2], c[1], c[2], o[1], o[2], o[3], 0f0, q[1], q[2], q[3], q[4])
end

float_at(at) = reinterpret(Float32, word_at(at))
function value_of(v::Value, i)
    v.stride == 0 && return v.all
    at = v.each.at + 4 * v.stride * (i - 1)
    return ntuple(k -> k <= v.stride ? float_at(at + 4 * (k - 1)) : k == 4 ? 1f0 : 0f0, Val(4))
end
side(p::Plot, i) = Side(value_of(points(p), i), value_of(p.color, i))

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

# #### A text that changes

# The turn around the z axis that a rotation stands for, as cosine and sine. TODO: texts that turn in 3D.
turn_of(q::V4) = (q[4]^2 - q[3]^2, 2 * q[3] * q[4])

# The outlines of the letters `range` of a text, around its anchor and before its rotation. `pieces` gets eight
# numbers for each piece: its start, control point and end, and where along the outline of its letter it starts and
# ends, as shares of the length.
struct Outlines
    boxes::Vector{V4}               # of each letter: left, bottom, right, top
    ranges::Vector{NTuple{2, Int}}  # of each letter: its first piece, counted from 0, and the number of pieces
end
function outlines!(pieces, p::Plot, range)
    out = Outlines(V4[], NTuple{2, Int}[])
    for i in range
        key, n = letter_key(p, i), 0
        for k in 1:length(PLACES)
            PLACES[k] == key && (n = k; break)
        end
        (n == 0 || p.letters[2i] == 0) && continue
        s, c, o, q = value_of(p.size, i), value_of(p.corner, i), value_of(p.offset, i), value_of(p.rotation, i)
        co, si = turn_of(q)
        x0, y0 = co * o[1] + si * o[2] + c[1], co * o[2] - si * o[1] + c[2] + s[2]
        first, last = OUTLINES[n], n < length(OUTLINES) ? OUTLINES[n + 1] : length(CONTOURS) ÷ 6
        l, b, r, t, sum = Inf32, Inf32, -Inf32, -Inf32, 0f0
        begins = length(pieces)
        for k in first:(last - 1)
            from = sum
            for j in 1:2:5
                x, y = x0 + s[1] * CONTOURS[6k + j], y0 - s[2] * CONTOURS[6k + j + 1]
                push!(pieces, x); push!(pieces, y)
                l = min(l, x); r = max(r, x); b = min(b, y); t = max(t, y)
            end
            e = length(pieces)
            sum += hypot(pieces[e - 1] - pieces[e - 5], pieces[e] - pieces[e - 4])
            push!(pieces, from); push!(pieces, sum)
        end
        for k in (begins + 7):8:length(pieces)
            pieces[k] /= sum; pieces[k + 1] /= sum
        end
        push!(out.boxes, (l, b, r, t)); push!(out.ranges, (begins ÷ 8, last - first))
    end
    return out
end
function box(list::Vector{V4})
    l, b, r, t = Inf32, Inf32, -Inf32, -Inf32
    for x in list
        l = min(l, x[1]); b = min(b, x[2]); r = max(r, x[3]); t = max(t, x[4])
    end
    return (l, b, r, t)
end

# The rectangles that draw a text of figure A while it becomes a text of figure B. All numbers are in the units of
# the text and around its anchor.
struct Change
    parts::Vector{Part}         # where the anchor is, for each rectangle
    numbers::Vector{Float32}    # `Area` in the shader, 36 numbers for each rectangle
    pieces::Vector{Float32}
end
Change() = Change(Part[], Float32[], Float32[])

function area!(change::Change, part, area::V4, a::V4, b::V4, height, q, ca, cb, from, to, inks)
    push!(change.parts, part)
    for x in (area, a, b, q, ca, cb), v in x
        push!(change.numbers, v)
    end
    push!(change.numbers, height); push!(change.numbers, 0f0)
    # The page takes floats, so the numbers of the pieces go as floats too.
    push!(change.numbers, from[1]); push!(change.numbers, from[2]); push!(change.numbers, to[1]); push!(change.numbers, to[2])
    push!(change.numbers, 0f0); push!(change.numbers, 0f0)
    for v in (inks[1], inks[2], inks[3], inks[4])
        push!(change.numbers, v)
    end
    return nothing
end
# How thick the strokes of a text are, and which share of the box around it is ink.
function ink(pieces, o::Outlines)
    isempty(o.ranges) && return (1f0, 1f0)
    area, long = 0f0, 0f0
    for k in o.ranges[1][1]:(o.ranges[end][1] + o.ranges[end][2] - 1)
        x(j) = pieces[8k + j]
        # Twice the area between each side of the two lines start-control-end and the origin; the curve lies between them.
        area += (x(1) * x(6) - x(5) * x(2)) / 3 + 2 * (x(1) * x(4) - x(3) * x(2) + x(3) * x(6) - x(5) * x(4)) / 3
        long += hypot(x(5) - x(1), x(6) - x(2))
    end
    area = abs(area) / 2
    b = box(o.boxes)
    return (2 * area / long, area / max((b[3] - b[1]) * (b[4] - b[2]), 1f-6))
end

# Add the text `is` of `a`, which becomes the text `js` of `b`, to both ways of changing it.
#
# For `melted`, the text is cut into upright strips. Liquid flows between letters, so a strip needs every letter
# that comes near it, and only those, which keeps the shader fast:
#
#     strip      |  1  |  2  |  3  |  4  |
#     text       Free  pendulum
#     letters    "Fre" "ree " …
#
# For `written`, each letter has its own rectangle.
function change!(melted::Change, written::Change, a::Plot, is, b::Plot, js, dim)
    old, new = outlines!(melted.pieces, a, is), outlines!(melted.pieces, b, js)
    A, B = box(old.boxes), box(new.boxes)
    isempty(old.boxes) && (A = B)
    isempty(new.boxes) && (B = A)
    isempty(old.boxes) && isempty(new.boxes) && return nothing
    q = value_of(b.rotation, js[1])
    height = max(A[4] - A[2], B[4] - B[2])
    sa, sb = side(a, is[1]), side(b, js[1])
    part() = tick(Side(sa.anchor, (1f0, 1f0, 1f0, 1f0)), Side(sb.anchor, (1f0, 1f0, 1f0, 1f0)), dim, 0, 0f0)
    room = 0.6f0 * height
    ia, ib = ink(melted.pieces, old), ink(melted.pieces, new)
    inks = (ia[1], ia[2], ib[1], ib[2])
    l, d, r, u = min(A[1], B[1]) - room, min(A[2], B[2]) - room, max(A[3], B[3]) + room, max(A[4], B[4]) + room
    n = max(1, ceil(Int, (r - l) / (0.8f0 * height)))
    for k in 1:n
        x, y = l + (r - l) * (k - 1) / n, l + (r - l) * k / n
        near(o, own, other) = begin
            first, last = 0, -1
            for i in 1:length(o.boxes)
                # The liquid also flows sideways, from the width of one text to that of the other.
                f(v) = other[1] + (v - own[1]) / max(own[3] - own[1], 1f-3) * (other[3] - other[1])
                e = o.boxes[i]
                min(e[1], f(e[1])) - room > y || max(e[3], f(e[3])) + room < x && continue
                min(e[1], f(e[1])) - room > y && continue
                last < 0 && (first = o.ranges[i][1])
                last = o.ranges[i][1] + o.ranges[i][2]
            end
            last < 0 ? (0f0, 0f0) : (Float32(first), Float32(last))
        end
        area!(melted, part(), (Float32(x), d, Float32(y), u), A, B, height, q, sa.color, sb.color, near(old, A, B), near(new, B, A), inks)
    end
    shift = length(written.pieces) ÷ 8 - (isempty(old.ranges) ? new.ranges[1][1] : old.ranges[1][1])
    for k in (8 * (isempty(old.ranges) ? new.ranges[1][1] : old.ranges[1][1]) + 1):length(melted.pieces)
        push!(written.pieces, melted.pieces[k])
    end
    for (o, first) in ((old, true), (new, false)), i in 1:length(o.boxes)
        e, m = o.boxes[i], 0.1f0 * height
        range = (Float32(o.ranges[i][1] + shift), Float32(o.ranges[i][1] + shift + o.ranges[i][2]))
        area!(written, part(), (e[1] - m, e[2] - m, e[3] + m, e[4] + m), A, B, height, q, sa.color, sb.color, first ? range : (0f0, 0f0), first ? (0f0, 0f0) : range, inks)
    end
    return nothing
end

# Whether a text is the same in both figures, so that its letters only have to move.
function same_text(a::Plot, is, b::Plot, js)
    length(is) == length(js) || return false
    for k in 0:(length(is) - 1)
        a.letters[2 * (is[1] + k) - 1] == b.letters[2 * (js[1] + k) - 1] && a.letters[2 * (is[1] + k)] == b.letters[2 * (js[1] + k)] || return false
    end
    return true
end
function text!(out, melted, written, a, is, b, js, dim)
    same_text(a, is, b, js) || return change!(melted, written, a, is, b, js, dim)
    for k in 0:(length(is) - 1)
        i, j = is[1] + k, js[1] + k
        push!(out, Part(side(a, i), side(b, j), dim, 0, 0f0, (a.letters[2i - 1], a.letters[2i]), letter_box(a, i), letter_box(b, j)))
    end
    return nothing
end
# A group that only one figure has. A segment shrinks towards the axis, and a text towards its middle.
function alone!(parts, p, range, dim, fade, s::Union{SceneState, Nothing})
    if p.kind == LINES
        one, two = side(p, range[1]), side(p, range[2])
        c = 3 - dim
        root = s === nothing || abs(one.anchor[c] - low(s, c)) < abs(two.anchor[c] - low(s, c)) ? one.anchor[c] : two.anchor[c]
        push!(parts, tick(one, one, dim, fade, root)); push!(parts, tick(two, two, dim, fade, root))
        return nothing
    end
    # The middle of the text, around its anchor.
    l, b, r, t = Inf32, Inf32, -Inf32, -Inf32
    for i in range, u in 0:1, v in 0:1
        e = letter_box(p, i); co, si = turn_of((e[9], e[10], e[11], e[12]))
        x, y = e[3] + u * e[1], e[4] + v * e[2]
        x, y = e[5] + co * x - si * y, e[6] + si * x + co * y
        l = min(l, x); r = max(r, x); b = min(b, y); t = max(t, y)
    end
    for i in range
        e = letter_box(p, i)
        push!(parts, Part(side(p, i), side(p, i), dim, fade, 0f0, (p.letters[2i - 1], p.letters[2i]), e, (0f0, 0f0, 0f0, 0f0, (l + r) / 2, (b + t) / 2, e[7], 0f0, e[9], e[10], e[11], e[12])))
    end
    return nothing
end

function parts(melted, written, a::Plot, b::Plot, sa::Union{SceneState, Nothing}, sb::Union{SceneState, Nothing})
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
                text!(out, melted, written, a, from[k]:(from[k + 1] - 1), b, to[k]:(to[k + 1] - 1), 0)
            elseif k < length(from)
                alone!(out, a, from[k]:(from[k + 1] - 1), 0, -1, sa)
            else
                alone!(out, b, to[k]:(to[k + 1] - 1), 0, 1, sb)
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
            alone!(out, a, from[k]:(from[k + 1] - 1), dim, -1, sa)
        else
            used[same] = true
            if a.kind == LINES
                for i in 0:1
                    push!(out, tick(side(a, from[k] + i), side(b, to[same] + i), dim, 0, 0f0))
                end
            else
                old, new = from[k]:(from[k + 1] - 1), to[same]:(to[same + 1] - 1)
                if same_text(a, old, b, new)
                    text!(out, melted, written, a, old, b, new, dim)
                else
                    # The same value, written with more or fewer digits.
                    alone!(out, a, old, dim, -1, sa); alone!(out, b, new, dim, 1, sb)
                end
            end
        end
    end
    for j in 1:(length(to) - 1)
        used[j] || alone!(out, b, to[j]:(to[j + 1] - 1), dim, 1, sb)
    end
    return out
end

# How much of its size a part has at the moment `time`. The old ones are gone before the new ones are half there.
size_at(p::Part, time) = p.fade == 0 ? 1f0 : p.fade < 0 ? 1 - ease(clamp(time / 0.6f0, 0f0, 1f0)) : ease(clamp((time - 0.4f0) / 0.6f0, 0f0, 1f0))
# Where the anchor of a part is at that moment, and how much of its colour it keeps.
function moved(p::Part, sa::SceneState, sb::SceneState, now::SceneState, time)
    t = ease(time)
    size = size_at(p, time)
    alpha = min(3 * size, 1f0)
    p.dim == 0 && return mix(p.a.anchor, p.b.anchor, t), alpha
    d, c = p.dim, 3 - p.dim
    from, s = p.fade > 0 ? (sb, p.b) : (sa, p.a)
    along = place_of(now, d, value_at(from, d, s.anchor[d]))
    across = s.anchor[c]
    if p.fade == 0
        across = mix(p.a.anchor[c], p.b.anchor[c], t)
        time == 1 && (along = p.b.anchor[d])
    else
        with_axis(x) = 2x < low(from, c) + high(from, c) ? x + low(now, c) - low(from, c) : x + high(now, c) - high(from, c)
        across = with_axis(across)
        p.letter[2] == 0 && (across = mix(with_axis(p.root), across, size))
    end
    outside = max(low(now, d) - along, along - high(now, d), 0f0)
    alpha *= max(1 - outside / 8, 0f0)
    return (d == 1 ? (along, across, s.anchor[3], 1f0) : (across, along, s.anchor[3], 1f0)), alpha
end
const NOTHING = Change()
# A plot of figure A and the plot of figure B that it becomes. If a plot has no such partner, it is both `a`
# and `b`, and `fade` says whether it disappears (-1) or appears (1).
struct Pair
    a::Plot
    b::Plot
    scene::Int
    fade::Int
    parts::Vector{Part}  # if not empty, the plot is drawn from these
    kind::UInt8          # which shader draws it
    change::Change       # the texts that change, for the kinds MELTED and WRITTEN
end
Pair(a, b, scene, fade) = Pair(a, b, scene, fade, Part[])
Pair(a, b, scene, fade, parts) = Pair(a, b, scene, fade, parts, UInt8(a.kind), NOTHING)
const MELTED, WRITTEN = 0x06, 0x07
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
by_parts(p::Plot) = (p.kind == LETTERS || p.kind == LINES && p.segments && p.width.stride == 0) && p.color.stride in (0, 4) && 0 < p.positions.count ÷ 12 <= 500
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
            melted, written = Change(), Change()
            list = parts(melted, written, a, b, same ? A.scenes[i] : nothing, same ? B.scenes[i] : nothing)
            isempty(list) || push!(PAIRS, Pair(a, b, scene, 0, list))
            if !isempty(melted.parts)
                push!(PAIRS, Pair(a, b, scene, 0, melted.parts, MELTED, melted)); push!(PAIRS, Pair(a, b, scene, 0, written.parts, WRITTEN, written))
            end
            isempty(list) && isempty(melted.parts) || continue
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
function uniforms!(bytes, p::Pair, scene, viewport, t, px, time, effect)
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
    word!(w, (clamp(time, 0f0, 1f0), Float32(effect), 0f0, 0f0))
    return nothing
end

function scene_at(i, t)
    s, e = FIGURES[1].scenes[i], FIGURES[2].scenes[i]
    return SceneState(s.id, s.parent, mix(s.viewport, e.viewport, t), s.background, mix(s.projectionview, e.projectionview, t))
end
# Whether a plot is drawn with this effect: 0 melts a text, 1 writes it.
shown(p::Pair, effect) = p.kind == MELTED ? effect == 0 : p.kind == WRITTEN ? effect == 1 : true
# The buffers of a plot that is drawn from its parts, at the moment `time`.
function send_parts(plot, p::Pair, time)
    n = length(p.parts)
    i = max(data_scene(FIGURES[1], p.scene), 1)
    sa, sb, now = FIGURES[1].scenes[i], FIGURES[2].scenes[i], scene_at(i, ease(time))
    resize!(BYTES, 16n); w = Words(BYTES, 1)
    for part in p.parts
        word!(w, moved(part, sa, sb, now, time)[1])
    end
    send(plot, Int32(1), BYTES); w.at = 1
    for part in p.parts
        c, alpha = mix(part.a.color, part.b.color, ease(time)), moved(part, sa, sb, now, time)[2]
        word!(w, (c[1], c[2], c[3], c[4] * alpha))
    end
    send(plot, Int32(2), BYTES)
    p.kind == UInt8(LETTERS) || return nothing
    resize!(BYTES, 48n); w.at = 1
    for part in p.parts
        size = size_at(part, time)
        word!(w, part.fade == 0 ? mix(part.from, part.to, ease(time)) : mix(part.to, part.from, size))
    end
    send(plot, Int32(3), BYTES)
    return nothing
end
function send_words(plot, slot, list, count)
    resize!(BYTES, 4count); w = Words(BYTES, 1)
    for x in list
        word!(w, x)
    end
    send(plot, slot, BYTES)
    return nothing
end

"""
Draw the figure at the moment `time`, from 0 (figure A) to 1 (figure B). `px` is the pixels of the screen in a
point, and `height` the height of the picture in points.
"""
function draw(time::Float32, px::Float32, height::Float32, effect::Int32)
    A, B = FIGURES[1], FIGURES[2]
    t = ease(clamp(time, 0f0, 1f0))
    c = mix(A.scenes[1].background, B.scenes[1].background, t)
    whole(x, n) = Int32(round(n * x))
    ccall((:start, "gpu"), Cvoid, (Int32, Int32, Int32), whole(c[1], 255), whole(c[2], 255), whole(c[3], 255))
    for i in 1:length(PAIRS)
        a, b, plot = PAIRS[i].a, PAIRS[i].b, Int32(i)
        shown(PAIRS[i], effect) || continue
        n = a.positions.count ÷ 12
        if !isempty(PAIRS[i].parts)
            send_parts(plot, PAIRS[i], clamp(time, 0f0, 1f0))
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
        shown(p, effect) || continue
        n = isempty(p.parts) ? a.positions.count ÷ 12 : length(p.parts)
        n == 0 && continue
        scene = scene_at(p.scene, t)
        x, y, w, h = scene.viewport
        viewport = (px * x, px * (height - y - h), px * w, px * h)
        uniforms!(BYTES, p, scene, viewport, t, px, time, effect); send(plot, Int32(0), BYTES)
        count = a.kind == FLAT ? a.faces.count ÷ 4 : a.kind == LINES ? (a.segments ? n ÷ 2 : n - 1) : n
        count > 0 && ccall((:draw, "gpu"), Cvoid, (Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32, Int32), plot, Int32(p.kind), a.shape, count, a.faces.at,
            whole(viewport[1], 64), whole(viewport[2], 64), whole(viewport[3], 64), whole(viewport[4], 64))
    end
    ccall((:finish, "gpu"), Cvoid, ())
    return nothing
end

# Give the page the outlines, and the letters of each plot that shows text. Called once, after the figures.
function send_letters()
    send_words(Int32(0), Int32(1), PIECES, max(length(PIECES), 6))
    for i in 1:length(PAIRS)
        p = PAIRS[i]
        if p.kind == MELTED || p.kind == WRITTEN
            send_words(Int32(i), Int32(3), p.change.numbers, length(p.change.numbers))
            send_words(Int32(i), Int32(4), UInt32[0, 0], 2)  # not used, but every letter shader has it
            send_words(Int32(i), Int32(5), p.change.pieces, length(p.change.pieces))
        elseif p.kind == UInt8(LETTERS) && !isempty(p.parts)
            list = UInt32[]
            for part in p.parts
                push!(list, part.letter[1]); push!(list, part.letter[2])
            end
            send_words(Int32(i), Int32(4), list, length(list))
        elseif !isempty(p.a.letters)
            send_words(Int32(i), Int32(4), p.a.letters, length(p.a.letters))
        end
    end
    return Int32(length(PIECES) ÷ 6)
end

const ENTRIES = [(receive, (Int32, Int32, Int32)), (send_letters, ()), (draw, (Float32, Float32, Float32, Int32))]

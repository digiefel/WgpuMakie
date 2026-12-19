# Images too large to send whole. Makie shows them with `heatmap(ax, Resampler(data))`, as in any
# backend. The viewer draws such a plot from a pyramid of tiles: it asks for the tiles of the visible
# part at the current zoom, and Julia answers each request with one call of Makie's resampling
# interface, `data(xrange, yrange)`, over the pixels of that tile. So a `Pyramid` gives tiles
# averaged from the full image, and a lazy matrix, such as a memory-mapped file, gives tiles without
# loading the rest of the image.

"""
    TILE_SIZE

The side of a tile of a `heatmap(Resampler(data))`, in pixels of its level of the pyramid.
"""
const TILE_SIZE = 256

# The plots under `plot` that the viewer gets. The viewer draws a `Resampler` heatmap from tiles,
# so the images that Makie's recipe keeps for other backends never reach it, and never compute.
_drawn_children(plot::AbstractPlot) = plot.plots
_drawn_children(::Makie.HeatmapShader) = Plot[]

# The message that draws `plot` from tiles: the size of its image, and where the image lies.
function _tiled_image_primitive(scene::Scene, plot::Makie.HeatmapShader)
    attr = plot.attributes
    resampler = plot.image[]
    nx, ny = size(resampler.data)
    xs, ys = attr[:x][], attr[:y][]
    # Pixel 1 of the image starts at `xs[1]` and its last ends at `xs[2]`, as in `image`.
    corners = Makie.apply_transform(attr[:transform_func][], [Point2d(xs[1], ys[1]), Point2d(xs[2], ys[2])])
    corners = isnothing(scene.float32convert) ? Point2f.(corners) : Makie.f32_convert(scene.float32convert, corners)
    colors = eltype(resampler.data) <: Colorant
    return Dict{String, Any}(
        "kind" => "tiled_image",
        "size" => UInt32[nx, ny],
        "tile_size" => UInt32(TILE_SIZE),
        "rect" => Float32[corners[1][1], corners[1][2], corners[2][1], corners[2][2]],
        "format" => colors ? "rgba8" : "r32f",
        "colormap" => colors ? nothing : _tiled_colormap(plot),
        "interpolate" => Bool(attr[:interpolate][]),
        "content" => UInt64(objectid(resampler.data)),
    )
end

# The colormap of a heatmap of values, as the recipe's overview image computed it from Makie's
# colormap attributes and the color range.
_tiled_colormap(plot::Makie.HeatmapShader) = _extract_colormap(plot.plots[1].attributes)

"""
    tile_indices(n, level, first, count; from_top = false)

The indices of the full image, from 1 to `n`, at the centres of `count` pixels of `level` from the
pixel `first` on (counted from 0), in a `LinRange`, as Makie's resampling interface takes them. A
pixel of `level` covers `2^level` pixels of the full image. With `from_top`, pixels count from index
`n` down, as the rows of a tile count from the top of the image; the range still rises.
"""
function tile_indices(n::Integer, level::Integer, first::Integer, count::Integer; from_top::Bool = false)
    scale = 2.0^level
    centre(p) = clamp(p * scale + (scale + 1) / 2, 1, n)
    lo, hi = centre(first), centre(first + count - 1)
    from_top && ((lo, hi) = (n + 1 - hi, n + 1 - lo))
    return LinRange(lo, hi, count)
end

"""
    tile_pixels(data, level, column, row) -> Matrix

The pixels of a tile of `data`, a source that Makie's resampling interface takes, as
`data(xrange, yrange)` gives them: x along the first dimension, y rising along the second. Level 0
has the size of `data`; each level above has half its pixels in x and in y, rounded up. Column 0 is
the left edge of the image and row 0 its top edge.
"""
function tile_pixels(data, level::Integer, column::Integer, row::Integer)
    nx, ny = size(data)
    lx, ly = cld(nx, 2^level), cld(ny, 2^level)
    x0, y0 = column * TILE_SIZE, row * TILE_SIZE
    w, h = min(TILE_SIZE, lx - x0), min(TILE_SIZE, ly - y0)
    (w > 0 && h > 0) || return nothing
    return data(tile_indices(nx, level, x0, w), tile_indices(ny, level, y0, h; from_top = true))
end

# The message with a tile's pixels, row by row from the top. An empty tile tells the viewer that
# the tile cannot be made, so it stops asking.
function _tile_message(plot_id::UInt64, (level, column, row), pixels)
    msg = Dict{String, Any}("op" => "tile", "plot_id" => plot_id, "level" => UInt32(level),
        "column" => UInt32(column), "row" => UInt32(row), "width" => UInt32(0), "height" => UInt32(0),
        "data" => pack_u8_buf(UInt8[]))
    isnothing(pixels) && return msg
    w, h = size(pixels)
    msg["width"], msg["height"] = UInt32(w), UInt32(h)
    msg["data"] = _tile_bytes(pixels)
    return msg
end

function _tile_bytes(pixels::AbstractMatrix{<:Colorant})
    w, h = size(pixels)
    bytes = Vector{UInt8}(undef, 4w * h)
    @inbounds for q in 1:h, i in 1:w
        c = RGBA{Float32}(pixels[i, h + 1 - q])
        base = 4 * ((q - 1) * w + i - 1)
        bytes[base + 1] = round(UInt8, clamp(c.r, 0.0f0, 1.0f0) * 255)
        bytes[base + 2] = round(UInt8, clamp(c.g, 0.0f0, 1.0f0) * 255)
        bytes[base + 3] = round(UInt8, clamp(c.b, 0.0f0, 1.0f0) * 255)
        bytes[base + 4] = round(UInt8, clamp(c.alpha, 0.0f0, 1.0f0) * 255)
    end
    return pack_u8_buf(bytes)
end

function _tile_bytes(pixels::AbstractMatrix{<:Real})
    w, h = size(pixels)
    return pack_f32_buf(Float32[pixels[i, h + 1 - q] for i in 1:w, q in 1:h][:])
end

# Answer the viewer's request for tiles, on a thread of its own, so that neither the REPL nor the
# events of the figure wait for the pixels.
function _request_tiles!(screen, msg::AbstractDict)
    plot_id = UInt64(msg["plot_id"])
    plot = get(screen.id_to_plot, plot_id, nothing)
    plot isa Makie.HeatmapShader || return nothing
    tiles = [(Int(t[1]), Int(t[2]), Int(t[3])) for t in msg["tiles"]]
    @lock screen.event_lock begin
        if isnothing(screen.tile_worker) || istaskdone(screen.tile_worker)
            screen.tile_worker = Threads.@spawn _answer_tiles(screen)
        end
    end
    put!(screen.tile_jobs, (plot_id, plot, tiles))
    return nothing
end

function _answer_tiles(screen)
    for (plot_id, plot, tiles) in screen.tile_jobs
        data = plot.image[].data
        for tile in tiles
            pixels = try
                tile_pixels(data, tile...)
            catch err
                @warn "Failed to make a tile of a heatmap" tile exception = (err, catch_backtrace())
                nothing
            end
            isnothing(screen.viewer) && return nothing
            send_msg!(screen.viewer, _tile_message(plot_id, tile, pixels))
        end
    end
    return nothing
end

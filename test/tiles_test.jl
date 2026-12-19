# A `Resampler` heatmap reaches the viewer as a tiled image, and each tile that the viewer asks for
# comes from Makie's resampling interface. Needs no viewer: the messages go to a function.

# The messages in the frames that `display_in_client` sends, batches opened.
function sent_messages(frames)
    msgs = Any[]
    open_batch(m) = get(m, "op", "") == "batch" ? foreach(open_batch, m["messages"]) : push!(msgs, m)
    for frame in frames
        open_batch(WgpuMakie.MsgPack.unpack(frame[5:end]))
    end
    return msgs
end

@testset "A Resampler heatmap is drawn from tiles that Julia makes on request" begin
    # Red rises along x and green along y, so each pixel tells where it lies.
    img = [RGBf(i / 1000, j / 600, 0) for i in 1:1000, j in 1:600]
    fig = Figure()
    ax = Axis(fig[1, 1])
    p = heatmap!(ax, Resampler(img))
    frames = Vector{UInt8}[]
    screen = WgpuMakie.display_in_client(frame -> push!(frames, frame), fig; size = (400, 300))
    plots = [m["plot"] for m in sent_messages(frames) if m["op"] == "upsert_plot"]
    tiled = only(filter(pl -> pl["primitive"]["kind"] == "tiled_image", plots))
    @test tiled["primitive"]["size"] == [1000, 600]
    @test tiled["primitive"]["format"] == "rgba8"
    # The images that Makie's recipe makes for other backends stay in Julia.
    @test !any(pl -> pl["primitive"]["kind"] == "mesh" && pl["scene_id"] == tiled["scene_id"], plots)

    # Level 1 has 500 × 300 pixels: its tile at column 1, row 0 holds the 244 × 256 pixels on the
    # right, from the top.
    empty!(frames)
    WgpuMakie.receive!(screen, WgpuMakie.MsgPack.pack(Dict("op" => "request_tiles", "plot_id" => tiled["id"], "tiles" => [[1, 1, 0], [1, 5, 0]])))
    tiles = Any[]
    for _ in 1:200
        tiles = [m for m in sent_messages(frames) if m["op"] == "tile"]
        length(tiles) == 2 && break
        sleep(0.05)
    end
    @test length(tiles) == 2
    tile = only(filter(t -> t["column"] == 1, tiles))
    @test (tile["column"], tile["row"], tile["width"], tile["height"]) == (1, 0, 244, 256)
    bytes = tile["data"]["bytes"]
    @test length(bytes) == 4 * 244 * 256
    # The first pixel is the top left of the tile: x near 2 × 256, y at the top of the image.
    @test bytes[1] ≈ round(UInt8, 513.5 / 1000 * 255) atol = 2
    @test bytes[2] ≈ 255 atol = 2
    # The last row is 256 pixels of level 1 lower down: 512 pixels of the full image.
    last = 4 * (244 * 255) + 1
    @test bytes[last + 1] ≈ round(UInt8, (600 - 511.5) / 600 * 255) atol = 2
    # A tile outside the image comes back empty, so the viewer stops asking for it.
    outside = only(filter(t -> t["column"] == 5, tiles))
    @test outside["width"] == 0 && isempty(outside["data"]["bytes"])
    close(screen)
end

@testset "Tile indices cover the centres of the pixels of a level" begin
    @test WgpuMakie.tile_indices(1000, 0, 0, 3) == LinRange(1, 3, 3)
    @test WgpuMakie.tile_indices(1000, 1, 0, 2) == LinRange(1.5, 3.5, 2)
    # Counted from the top, the first pixel of level 1 is the pair 999 and 1000.
    @test WgpuMakie.tile_indices(1000, 1, 0, 1; from_top = true) == LinRange(999.5, 999.5, 1)
    # The last pixel of an odd level ends at the edge of the image.
    @test WgpuMakie.tile_indices(5, 1, 2, 1) == LinRange(5, 5, 1)
end

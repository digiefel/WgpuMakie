// Where a segment of a line can appear, for cull.wgsl: around its two points, as far as `vs_main` widens it.
fn piece_bounds(piece: u32) -> Bounds {
    let first = select(piece, piece * 2u, u.is_segments != 0u);
    if (!is_valid_pt(positions[first].xyz) || !is_valid_pt(positions[first + 1u].xyz)) {
        return empty_bounds();
    }
    var linewidth = u.uniform_linewidth;
    if (u.has_vertex_width != 0u) {
        linewidth = max(linewidths[orig_indices[first]], linewidths[orig_indices[first + 1u]]);
    }
    // The corners lie half the width and one pixel away, both along the segment and across it.
    let reach = 1.4143 * (0.5 * max(0.8, linewidth * u.px_per_unit) + 1.0);
    var bounds = empty_bounds();
    for (var k = 0u; k < 2u; k++) {
        var clip = to_clip(first + k);
        clip.z = (clip.z + clip.w * u.depth_shift) * 0.5 + clip.w * 0.5;
        if (u.first_layer != NO_LAYER) {
            clip.z = layer_depth(u.first_layer + piece) * clip.w;
        }
        bounds = with_point(bounds, clip, reach);
    }
    return bounds;
}

fn size_of(word: u32, bits: u32) -> u32 {
    return countOneBits(bits);
}

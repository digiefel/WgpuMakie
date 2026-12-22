// Where the marker of a point can appear, for cull.wgsl: at the corners of the square that `vs_main` draws.
fn piece_bounds(piece: u32) -> Bounds {
    let marker = marker_of(piece);
    var bounds = empty_bounds();
    for (var corner = 0u; corner < 4u; corner++) {
        let at = sprite_corner(corner, piece, marker.size, marker.corner, marker.offset, marker.rotation);
        if (!at.visible) {
            return empty_bounds();
        }
        bounds = with_point(bounds, at.clip_pos, 0.0);
    }
    return bounds;
}

fn size_of(word: u32, bits: u32) -> u32 {
    return countOneBits(bits);
}

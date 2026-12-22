// Where a piece of a mesh can appear, for cull.wgsl: inside the box around their corners.

fn piece_bounds(piece: u32) -> Bounds {
    let low = mesh_pieces[piece].low;
    let high = mesh_pieces[piece].high;
    var bounds = empty_bounds();
    for (var corner = 0u; corner < 8u; corner++) {
        let far = vec3<bool>((corner & 1u) != 0u, (corner & 2u) != 0u, (corner & 4u) != 0u);
        bounds = with_point(bounds, clip_of(u.model * vec4<f32>(select(low, high, far), 1.0)), 0.0);
    }
    if (u.first_layer != NO_LAYER) {
        bounds.nearest = layer_depth(u.first_layer + mesh_pieces[piece].layer);
    }
    return bounds;
}

// Where the mesh of a point can appear, for cull.wgsl: inside the box around the mesh, moved as `vs_main` moves it.
fn piece_bounds(piece: u32) -> Bounds {
    var bounds = empty_bounds();
    for (var corner = 0u; corner < 8u; corner++) {
        let far = vec3<bool>((corner & 1u) != 0u, (corner & 2u) != 0u, (corner & 4u) != 0u);
        bounds = with_point(bounds, clip_of(mesh_point(piece, select(cull.mesh_low, cull.mesh_high, far))), 0.0);
    }
    return bounds;
}

fn size_of(word: u32, bits: u32) -> u32 {
    return countOneBits(bits);
}

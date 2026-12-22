// Where a group of triangles of a mesh can appear, for cull.wgsl: inside the box around their corners.

// The lowest and then the highest corner of the box of each group. Their fourth numbers hold the highest layer
// of the group: its lower 16 bits and the rest. `group_boxes` in gpu_resources.rs makes them.
@group(0) @binding(5) var<storage, read> boxes: array<vec4<f32>>;

fn piece_bounds(piece: u32) -> Bounds {
    let low = boxes[2u * piece].xyz;
    let high = boxes[2u * piece + 1u].xyz;
    var bounds = empty_bounds();
    for (var corner = 0u; corner < 8u; corner++) {
        let far = vec3<bool>((corner & 1u) != 0u, (corner & 2u) != 0u, (corner & 4u) != 0u);
        bounds = with_point(bounds, clip_of(u.model * vec4<f32>(select(low, high, far), 1.0)), 0.0);
    }
    if (u.first_layer != NO_LAYER) {
        let layer = u32(boxes[2u * piece].w) + 65536u * u32(boxes[2u * piece + 1u].w);
        bounds.nearest = layer_depth(u.first_layer + layer);
    }
    return bounds;
}

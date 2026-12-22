// Make the levels of `farthest` in cull.wgsl from the depth of the picture. The texture may be larger than the
// picture. Outside the picture nothing shows, so there the depth is 0, which hides every piece.

@group(0) @binding(0) var depth: texture_depth_multisampled_2d;
@group(0) @binding(1) var to: texture_storage_2d<r32float, write>;
@group(0) @binding(2) var from_level: texture_2d<f32>;

fn farthest_sample(at: vec2<u32>) -> f32 {
    if (any(at >= textureDimensions(depth))) {
        return 0.0;
    }
    return max(max(textureLoad(depth, at, 0), textureLoad(depth, at, 1)), max(textureLoad(depth, at, 2), textureLoad(depth, at, 3)));
}

@compute @workgroup_size(8, 8)
fn cs_first(@builtin(global_invocation_id) id: vec3<u32>) {
    let at = id.xy * 2u;
    let largest = max(
        max(farthest_sample(at), farthest_sample(at + vec2<u32>(1u, 0u))),
        max(farthest_sample(at + vec2<u32>(0u, 1u)), farthest_sample(at + vec2<u32>(1u, 1u))),
    );
    textureStore(to, id.xy, vec4<f32>(largest));
}

// The size of a level is half that of the one before, and at least 1.
@compute @workgroup_size(8, 8)
fn cs_next(@builtin(global_invocation_id) id: vec3<u32>) {
    let end = textureDimensions(from_level) - 1u;
    let at = id.xy * 2u;
    let largest = max(
        max(textureLoad(from_level, min(at, end), 0).r, textureLoad(from_level, min(at + vec2<u32>(1u, 0u), end), 0).r),
        max(textureLoad(from_level, min(at + vec2<u32>(0u, 1u), end), 0).r, textureLoad(from_level, min(at + vec2<u32>(1u, 1u), end), 0).r),
    );
    textureStore(to, id.xy, vec4<f32>(largest));
}

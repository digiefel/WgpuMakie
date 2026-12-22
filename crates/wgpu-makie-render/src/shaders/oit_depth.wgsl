// Copy the depth of the opaque plots into a texture with one sample for each pixel: the farthest of the four.

@group(0) @binding(0) var depth: texture_depth_multisampled_2d;

@vertex
fn vs_main(@builtin(vertex_index) vid: u32) -> @builtin(position) vec4<f32> {
    return vec4<f32>(f32(vid & 1u) * 4.0 - 1.0, f32(vid >> 1u) * 4.0 - 1.0, 0.0, 1.0);
}

struct Out {
    @location(0) accum: vec4<f32>,  // not written
    @location(1) reveal: vec4<f32>, // not written
    @builtin(frag_depth) depth: f32,
};

@fragment
fn fs_main(@builtin(position) position: vec4<f32>) -> Out {
    let at = vec2<u32>(position.xy);
    let farthest = max(max(textureLoad(depth, at, 0), textureLoad(depth, at, 1)), max(textureLoad(depth, at, 2), textureLoad(depth, at, 3)));
    return Out(vec4<f32>(0.0), vec4<f32>(0.0), farthest);
}

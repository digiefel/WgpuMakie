// Transparent plots add up in two textures, whatever the order they are drawn in: `accum` holds the sum of
// their colours, and `reveal` how much of the background still shows. oit.rs explains why there are two of each.
//
// `reveal_flat` has a number for each of the four samples of a pixel (r, g, b and a). They differ where the
// edge of an opaque plot crosses the pixel, because some transparent pieces are behind that plot.

@group(0) @binding(0) var accum_flat: texture_2d<f32>;
@group(0) @binding(1) var reveal_flat: texture_2d<f32>;
@group(0) @binding(2) var accum_meshes: texture_multisampled_2d<f32>;
@group(0) @binding(3) var reveal_meshes: texture_multisampled_2d<f32>;

// A triangle that covers the picture.
@vertex
fn vs_main(@builtin(vertex_index) vid: u32) -> @builtin(position) vec4<f32> {
    return vec4<f32>(f32(vid & 1u) * 4.0 - 1.0, f32(vid >> 1u) * 4.0 - 1.0, 0.0, 1.0);
}

fn mixed(accum: vec4<f32>, reveal: f32) -> vec4<f32> {
    if (reveal >= 0.9999) {
        discard;
    }
    return vec4<f32>(accum.rgb / max(accum.a, 1e-5), clamp(1.0 - reveal, 0.0, 1.0));
}

// For a picture without transparent meshes.
@fragment
fn fs_flat(@builtin(position) position: vec4<f32>, @builtin(sample_index) sample: u32) -> @location(0) vec4<f32> {
    let at = vec2<u32>(position.xy);
    return mixed(textureLoad(accum_flat, at, 0), textureLoad(reveal_flat, at, 0)[sample]);
}

@fragment
fn fs_meshes(@builtin(position) position: vec4<f32>, @builtin(sample_index) sample: u32) -> @location(0) vec4<f32> {
    let at = vec2<u32>(position.xy);
    return mixed(
        textureLoad(accum_flat, at, 0) + textureLoad(accum_meshes, at, sample),
        textureLoad(reveal_flat, at, 0)[sample] * textureLoad(reveal_meshes, at, sample).r,
    );
}

// The four places in a pixel where the graphics card keeps a colour and a depth, in pixels from its centre.
//
// An opaque marker or line covers some of these places and leaves the others. So where they overlap, the
// background doesn't show between them, whatever the order they are drawn in.
const SAMPLES_X = vec4<f32>(-0.125, 0.375, -0.375, 0.125);
const SAMPLES_Y = vec4<f32>(-0.375, -0.125, 0.125, 0.375);

struct CoveredOut {
    @location(0) color: vec4<f32>,
    @builtin(sample_mask) covered: u32,
};

// The mask that tells the graphics card which places are covered.
fn sample_mask(covers: vec4<bool>) -> u32 {
    let one = select(vec4<u32>(0u), vec4<u32>(1u, 2u, 4u, 8u), covers);
    return one.x | one.y | one.z | one.w;
}

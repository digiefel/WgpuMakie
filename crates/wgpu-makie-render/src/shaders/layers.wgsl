// In a flat plot, such as one in a 2D axis, a piece that is drawn later covers the earlier ones. If a figure
// has large flat plots, layers.rs numbers their pieces in the order of drawing, and these numbers, the
// *layers*, take the place of the depth.
const NO_LAYER: u32 = 0xffffffffu;

// The depth of a layer. Neighbouring numbers of type f32 differ by 1 in their bits, so this gives each of 200
// million layers its own depth, four such steps nearer than the layer below it.
fn layer_depth(layer: u32) -> f32 {
    return bitcast<f32>(0x3f7ffff0u - 4u * layer);
}

// The depth of a point in the picture, from 0 to `w`. `z` is its depth in the clip space of OpenGL, which Makie's
// cameras use, from -w to w.
//
// A point at the very edge of what the camera shows stays in the picture, whichever way the numbers are rounded.
// Makie puts labels there: its 2D cameras show heights up to 10,000, and `textlabel!` draws at 10,000.
fn picture_depth(z: f32, w: f32, shift: f32) -> f32 {
    let depth = 0.5 * z + 0.5 * w + w * shift;
    let shown = clamp(depth, 0.0, max(w, 0.0));
    return select(depth, shown, abs(depth - shown) <= 1e-6 * w);
}

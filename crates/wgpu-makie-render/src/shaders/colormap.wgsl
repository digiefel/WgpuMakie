// Pictures and colormaps are lists of numbers in a buffer. A texture would do the same, but Safari takes about
// 0.3 s longer to compile each shader that reads one.

struct Picture {
    width: u32,
    nearest: u32,        // 1 = take the nearest color of a colormap instead of mixing two
    texels: array<u32>,  // row by row, each a color of four bytes, or one f32
};

// The color of `val` in the colormap of the plot, which is a picture with a single row. Each shader that comes
// after this file declares `colormap`, and the range and the colors outside of it in its uniforms `u`.
fn eval_cmap(val: f32) -> vec4<f32> {
    let cmin = u.colorrange.x;
    let cmax = u.colorrange.y;
    if (val < cmin) {
        return u.lowclip_color;
    } else if (val > cmax) {
        return u.highclip_color;
    } else if (!(val >= cmin && val <= cmax)) {
        return u.nan_color;
    }
    let last = max(colormap.width, 1u) - 1u;
    let at = clamp((val - cmin) / max(cmax - cmin, 1e-20), 0.0, 1.0) * f32(last);
    if (colormap.nearest != 0u) {
        return unpack4x8unorm(colormap.texels[min(u32(at + 0.5), last)]);
    }
    let below = min(u32(at), last);
    let above = min(below + 1u, last);
    return mix(unpack4x8unorm(colormap.texels[below]), unpack4x8unorm(colormap.texels[above]), at - f32(below));
}

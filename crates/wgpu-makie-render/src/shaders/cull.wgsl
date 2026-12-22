// Find the pieces of a plot that something nearer hides completely. A piece is what a plot draws many of:
// a marker, a segment of a line, a mesh of a mesh scatter plot, or a few triangles of a mesh. cull.rs explains
// when this shader runs.
//
// This file continues sprites.wgsl, lines.wgsl, meshscatter.wgsl or mesh.wgsl, and a file for each of them with
// two functions. `piece_bounds` says where a piece can appear. `size_of` says how many numbers the pieces of a
// word of 32 bits take in a list of lists.wgsl, for the bits that are set.

// The rectangle that holds a piece on the screen, in pixels from the top left corner of the viewport, and
// the depth of its nearest point.
struct Bounds {
    low: vec2<f32>,
    high: vec2<f32>,
    nearest: f32,
    state: u32,
};
const NO_BOUNDS: u32 = 0u;      // the piece draws nothing
const HAS_BOUNDS: u32 = 1u;
const UNKNOWN_BOUNDS: u32 = 2u; // part of the piece is behind the camera, so draw it

struct Cull {
    origin: vec2<f32>, // the top left corner of the viewport, in pixels of the picture
    size: vec2<f32>,   // the size of the viewport in pixels
    mesh_low: vec3<f32>,  // the box around the mesh of a mesh scatter plot
    count: u32,           // the number of pieces
    mesh_high: vec3<f32>,
    levels: u32,          // the number of levels of `farthest`
    transparent: u32,     // whether the pieces show what is behind them
};

@group(1) @binding(0) var<uniform> cull: Cull;
// The picture's depth at a smaller size, in several levels. A texel of level 0 holds the largest depth of
// 2 x 2 pixels, and one of each next level the largest of 2 x 2 texels: a piece farther away than that is
// hidden everywhere in the texel.
@group(1) @binding(1) var farthest: texture_2d<f32>;
// A bit for each piece: whether it was visible in the last frame, and then whether it is visible now.
@group(1) @binding(2) var<storage, read_write> visible: array<u32>;
// A bit for each piece that still has to be drawn in this frame.
@group(1) @binding(3) var<storage, read_write> missing: array<u32>;
// How much each group of 1024 pieces adds to the two lists of lists.wgsl, as `size_of` says.
@group(1) @binding(4) var<storage, read_write> counts: array<vec2<u32>>;

var<workgroup> visible_count: atomic<u32>;
var<workgroup> missing_count: atomic<u32>;

fn empty_bounds() -> Bounds {
    return Bounds(vec2<f32>(1e30), vec2<f32>(-1e30), 1e30, NO_BOUNDS);
}

// `bounds` with the point `clip`, in clip space, and `margin` pixels around it.
fn with_point(bounds: Bounds, clip: vec4<f32>, margin: f32) -> Bounds {
    if (bounds.state == UNKNOWN_BOUNDS || !(clip.w > 1e-5)) {
        return Bounds(vec2<f32>(0.0), vec2<f32>(0.0), 0.0, UNKNOWN_BOUNDS);
    }
    let ndc = clip.xyz / clip.w;
    let at = (ndc.xy * vec2<f32>(0.5, -0.5) + vec2<f32>(0.5)) * cull.size;
    return Bounds(min(bounds.low, at - margin), max(bounds.high, at + margin), min(bounds.nearest, ndc.z), HAS_BOUNDS);
}

fn is_visible(piece: u32) -> bool {
    let bounds = piece_bounds(piece);
    if (bounds.state != HAS_BOUNDS) {
        return bounds.state == UNKNOWN_BOUNDS;
    }
    // Half a pixel more on each side, because the samples of a pixel lie around its centre.
    let low = max(bounds.low - 0.5, vec2<f32>(0.0));
    let high = min(bounds.high + 0.5, cull.size - 1.0);
    if (any(low > high)) {
        return true; // outside the viewport, where the graphics card leaves it out itself
    }
    // The level where the piece reaches over at most 4 x 4 texels.
    let extent = max(max(high.x - low.x, high.y - low.y), 1.0);
    let level = u32(clamp(ceil(log2(extent / 3.0)) - 1.0, 0.0, f32(cull.levels - 1u)));
    let first = vec2<u32>(cull.origin + low) >> vec2<u32>(level + 1u);
    let last = vec2<u32>(cull.origin + high) >> vec2<u32>(level + 1u);
    // The graphics card may round the depth of a piece differently, which must not hide the piece behind itself.
    let nearest = bounds.nearest - 1e-6;
    for (var y = first.y; y <= last.y; y++) {
        for (var x = first.x; x <= last.x; x++) {
            if (textureLoad(farthest, vec2<u32>(x, y), level).r >= nearest) {
                return true;
            }
        }
    }
    return false;
}

// Each invocation tests 32 pieces, which fill one number of `visible`, and each workgroup 1024.
@compute @workgroup_size(32)
fn cs_test(@builtin(workgroup_id) group: vec3<u32>, @builtin(local_invocation_index) local: u32) {
    let word = group.x * 32u + local;
    let end = min(word * 32u + 32u, cull.count);
    var now = 0u;
    for (var piece = word * 32u; piece < end; piece++) {
        now |= select(0u, 1u, is_visible(piece)) << (piece % 32u);
    }
    if (word * 32u < cull.count) {
        let draw = select(now & ~visible[word], now, cull.transparent != 0u);
        visible[word] = now;
        missing[word] = draw;
        atomicAdd(&visible_count, size_of(word, now));
        atomicAdd(&missing_count, size_of(word, draw));
    }
    workgroupBarrier();
    if (local == 0u) {
        counts[group.x] = vec2<u32>(atomicLoad(&visible_count), atomicLoad(&missing_count));
    }
}

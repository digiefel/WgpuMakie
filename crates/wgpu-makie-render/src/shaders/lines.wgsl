// Screen-space instanced polyline and line-segment shader (color and GPU picking entry points).

struct Uniforms {
    proj_view: mat4x4<f32>,
    model: mat4x4<f32>,
    uniform_color: vec4<f32>,
    lowclip_color: vec4<f32>,
    highclip_color: vec4<f32>,
    nan_color: vec4<f32>,
    clip_planes: array<vec4<f32>, 8>,
    resolution: vec2<f32>,
    colorrange: vec2<f32>,
    px_per_unit: f32,
    depth_shift: f32,
    uniform_linewidth: f32,
    is_segments: u32,
    color_mode: u32,      // 0=uniform, 1=per-vertex RGBA, 2=per-vertex scalar+cmap
    hard_edges: u32,      // 1 = each sample of a pixel is in the line or outside it
    has_vertex_width: u32,
    num_clip_planes: u32,
    object_id: u32,
    pattern_len: f32,
    linecap: u32,
    has_pattern: u32,
    // The layer of the first piece, or NO_LAYER, and then the depth that the plot has without layers.
    first_layer: u32,
    flat_depth: f32,
    _pad0: u32,
    _pad1: u32,
};

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> positions: array<vec4<f32>>;
@group(0) @binding(2) var<storage, read> colors: array<vec4<f32>>;
@group(0) @binding(3) var<storage, read> scalar_colors: array<f32>;
@group(0) @binding(4) var<storage, read> linewidths: array<f32>;
@group(0) @binding(5) var<storage, read> orig_indices: array<u32>;
@group(0) @binding(6) var cmap_tex: texture_2d<f32>;
@group(0) @binding(7) var cmap_samp: sampler;
// Makie's dash pattern: a signed distance, in line widths, sampled evenly over one period of
// `pattern_len` line widths. The line is drawn where it is below 0.
@group(0) @binding(8) var<storage, read> pattern: array<f32>;
// The distance along the line to each point, in pixels.
@group(0) @binding(9) var<storage, read> lengths: array<f32>;

struct VsOut {
    // `cull.rs` may draw the depth first and then the colour, and both have to give a point the same depth.
    @builtin(position) @invariant clip_pos: vec4<f32>,
    @location(0) quad_sdf: vec2<f32>,
    @location(1) halfwidth: f32,
    @location(2) seg_len: f32,
    @location(3) color: vec4<f32>,
    @location(4) @interpolate(flat) instance_id: u32,
    @location(5) @interpolate(flat) join_caps: vec2<f32>,
    // On the screen: the point before the segment and its first point, then its last point and the next one.
    @location(6) @interpolate(flat) before_start: vec4<f32>,
    @location(7) @interpolate(flat) end_after: vec4<f32>,
    // Whether to compare with the segment before and with the one after, and whether those two
    // join another segment at their far ends.
    @location(8) @interpolate(flat) neighbors: vec4<f32>,
    @location(9) pos_px: vec2<f32>,
    // The distance along the line to the first point of the segment, in pixels.
    @location(10) @interpolate(flat) start_length: f32,
    // How much of its color a line keeps that is thinner than the 0.8 pixels it is drawn with, as in GLMakie.
    @location(11) weight: f32,
};

fn is_valid_pt(p: vec3<f32>) -> bool {
    return all(p == p) && abs(p.x) < 1e30 && abs(p.y) < 1e30 && abs(p.z) < 1e30;
}

fn fetch_color(idx: u32) -> vec4<f32> {
    if (u.color_mode == 1u) {
        return colors[idx];
    } else if (u.color_mode == 2u) {
        let val = scalar_colors[idx];
        return vec4<f32>(val, 0.0, 0.0, 0.0);
    }
    return u.uniform_color;
}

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
    let span = max(cmax - cmin, 1e-20);
    var i01 = clamp((val - cmin) / span, 0.0, 1.0);
    let tex_w = f32(textureDimensions(cmap_tex, 0).x);
    let step = 1.0 / max(tex_w, 1.0);
    i01 = (1.0 - step) * i01 + 0.5 * step;
    return textureSampleLevel(cmap_tex, cmap_samp, vec2<f32>(i01, 0.5), 0.0);
}

fn to_screen(clip: vec4<f32>) -> vec3<f32> {
    let ndc = clip.xyz / clip.w;
    let xy = (ndc.xy * 0.5 + 0.5) * u.px_per_unit * u.resolution;
    return vec3<f32>(xy, ndc.z);
}

fn to_clip(idx: u32) -> vec4<f32> {
    return u.proj_view * (u.model * vec4<f32>(positions[idx].xyz, 1.0));
}

// `piece` is the index of a segment.
@vertex
fn vs_main(@builtin(vertex_index) vid: u32, @location(0) piece: u32) -> VsOut {
    var out: VsOut;
    let idx0 = select(piece, piece * 2u, u.is_segments != 0u);
    let idx1 = idx0 + 1u;

    let p0_raw = positions[idx0].xyz;
    let p1_raw = positions[idx1].xyz;

    // Cull NaN / Inf gaps cleanly
    if (!is_valid_pt(p0_raw) || !is_valid_pt(p1_raw)) {
        out.clip_pos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
        out.quad_sdf = vec2<f32>(0.0);
        out.halfwidth = 0.0;
        out.seg_len = 0.0;
        out.color = vec4<f32>(0.0);
        out.instance_id = 0u;
        out.join_caps = vec2<f32>(0.0);
        out.start_length = 0.0;
        return out;
    }

    let n_pts = arrayLength(&positions);
    var has_prev = false;
    if (u.is_segments == 0u && idx0 > 0u) {
        has_prev = is_valid_pt(positions[idx0 - 1u].xyz);
    }
    var has_next = false;
    if (u.is_segments == 0u && idx1 + 1u < n_pts) {
        has_next = is_valid_pt(positions[idx1 + 1u].xyz);
    }
    out.join_caps = vec2<f32>(select(0.0, 1.0, has_prev), select(0.0, 1.0, has_next));

    // The corners of a triangle strip: at the start of the segment and then at its end, on both sides.
    var qx = f32(vid >> 1u);
    let qy = f32(vid & 1u) * 2.0 - 1.0;

    let w0_world = u.model * vec4<f32>(p0_raw, 1.0);
    let w1_world = u.model * vec4<f32>(p1_raw, 1.0);

    var c0 = to_clip(idx0);
    var c1 = to_clip(idx1);

    // Where clip planes cut the segment, the quad ends there.
    var visible = vec2<f32>(0.0, 1.0);
    for (var k = 0u; k < u.num_clip_planes; k++) {
        let d0 = dot(w0_world.xyz, u.clip_planes[k].xyz) - u.clip_planes[k].w;
        let d1 = dot(w1_world.xyz, u.clip_planes[k].xyz) - u.clip_planes[k].w;
        if (d0 < 0.0 && d1 < 0.0) {
            visible = vec2<f32>(1.0, 0.0);
        } else if (d0 < 0.0) {
            visible.x = max(visible.x, d0 / (d0 - d1));
        } else if (d1 < 0.0) {
            visible.y = min(visible.y, d0 / (d0 - d1));
        }
    }
    if (visible.x >= visible.y) {
        out.clip_pos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
        return out;
    }
    let at_end = qx > 0.5;
    qx = select(visible.x, visible.y, at_end);

    // Compare with the neighbors, unless a point is behind the camera or each point has its own width.
    let before = to_clip(select(idx0, idx0 - 1u, has_prev));
    let after = to_clip(select(idx1, idx1 + 1u, has_next));
    let comparable = u.has_vertex_width == 0u && min(c0.w, c1.w) > 1e-5;
    let far_start = has_prev && idx0 > 1u && is_valid_pt(positions[max(idx0, 2u) - 2u].xyz);
    let far_end = has_next && idx1 + 2u < n_pts && is_valid_pt(positions[min(idx1 + 2u, n_pts - 1u)].xyz);
    out.neighbors = select(vec4<f32>(0.0), vec4<f32>(1.0), vec4<bool>(
        comparable && has_prev && before.w > 1e-5,
        comparable && has_next && after.w > 1e-5,
        far_start,
        far_end,
    ));
    out.before_start = vec4<f32>(to_screen(before).xy, to_screen(c0).xy);
    out.end_after = vec4<f32>(to_screen(c1).xy, to_screen(after).xy);

    // Simple near-plane guard when w <= 0
    if (c0.w <= 1e-5 && c1.w <= 1e-5) {
        out.clip_pos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
        return out;
    }
    if (c0.w <= 1e-5) {
        let t = (1e-4 - c0.w) / max(c1.w - c0.w, 1e-6);
        c0 = mix(c0, c1, clamp(t, 0.0, 1.0));
    } else if (c1.w <= 1e-5) {
        let t = (1e-4 - c1.w) / max(c0.w - c1.w, 1e-6);
        c1 = mix(c1, c0, clamp(t, 0.0, 1.0));
    }

    let s0 = to_screen(c0);
    let s1 = to_screen(c1);
    let diff = s1.xy - s0.xy;
    let seg_len = length(diff);
    let dir = select(vec2<f32>(1.0, 0.0), diff / seg_len, seg_len > 1e-4);
    let norm = vec2<f32>(-dir.y, dir.x);

    // Colors and widths are those of all the points, of which only some are drawn.
    let point0 = orig_indices[idx0];
    let point1 = orig_indices[idx1];
    let lw_raw = select(u.uniform_linewidth, select(linewidths[point0], linewidths[point1], at_end), u.has_vertex_width != 0u);
    let lw_px = max(0.8, lw_raw * u.px_per_unit);
    out.weight = clamp(lw_raw * u.px_per_unit / 0.8, 0.0, 1.0);
    let halfwidth = 0.5 * lw_px;
    let aa_pad = 1.0;
    let ext = halfwidth + aa_pad;

    let pos_px = mix(s0.xy, s1.xy, qx) + dir * ((qx * 2.0 - 1.0) * ext) + norm * (qy * ext);
    out.pos_px = pos_px;
    let z_wgpu = select(picture_depth(mix(s0.z, s1.z, qx), 1.0, 0.5 * u.depth_shift), layer_depth(u.first_layer + piece), u.first_layer != NO_LAYER);
    let ndc_xy = (pos_px / (u.px_per_unit * u.resolution)) * 2.0 - 1.0;

    out.clip_pos = vec4<f32>(ndc_xy, z_wgpu, 1.0);
    out.quad_sdf = vec2<f32>(mix(-ext, seg_len + ext, qx), qy * ext);
    out.halfwidth = halfwidth;
    out.seg_len = seg_len;
    out.start_length = select(0.0, lengths[idx0], u.has_pattern != 0u && u.is_segments == 0u);
    let col0 = fetch_color(point0);
    let col1 = fetch_color(point1);
    out.color = mix(col0, col1, qx);
    out.instance_id = select(point0, point1, at_end);
    return out;
}

// The distance from `p` to the segment between `joint`, where it joins another one, and `other`.
fn distance_from_joint(p: vec2<f32>, joint: vec2<f32>, other: vec2<f32>, other_joined: bool, halfwidth: f32) -> f32 {
    let seg_len = distance(joint, other);
    let dir = select(vec2<f32>(1.0, 0.0), (other - joint) / seg_len, seg_len > 1e-4);
    let x = dot(p - joint, dir);
    let y = abs(dot(p - joint, vec2<f32>(-dir.y, dir.x)));
    if (x < 0.0) {
        return distance(p, joint);
    } else if (x <= seg_len) {
        return y;
    } else if (other_joined || u.linecap == 2u) {
        return distance(p, other);
    } else if (u.linecap == 1u) {
        return max(x - seg_len, y);
    }
    return max(x - seg_len + halfwidth, y);
}

// Whether the segment from `joint` to `after` is nearer to `p` than the one from `before` to `joint`.
fn after_is_nearer(p: vec2<f32>, before: vec2<f32>, joint: vec2<f32>, after: vec2<f32>, joined: vec2<f32>, halfwidth: f32) -> bool {
    return distance_from_joint(p, joint, after, joined.y > 0.5, halfwidth)
        < distance_from_joint(p, joint, before, joined.x > 0.5, halfwidth);
}

// Only the nearer of two joined segments draws a pixel. If both did, their soft edges would add up,
// and a line with more points would look thicker. Both segments compare the same numbers, so
// exactly one of the two is left out, and at least one segment draws each pixel of the line.
fn neighbor_draws(in: VsOut) -> bool {
    // Interpolation gives the two segments slightly different positions for the same pixel.
    let p = round(in.pos_px * 16.0) / 16.0;
    let start = in.before_start.zw;
    let end = in.end_after.xy;
    let w = in.halfwidth;
    return (in.neighbors.x > 0.5 &&
            !after_is_nearer(p, in.before_start.xy, start, end, vec2<f32>(in.neighbors.z, in.join_caps.y), w))
        || (in.neighbors.y > 0.5 &&
            after_is_nearer(p, start, end, in.end_after.zw, vec2<f32>(in.join_caps.x, in.neighbors.w), w));
}

// The signed distance to the nearest dash, in pixels, at `along` pixels along the line. Between two
// samples, the value is interpolated, as a texture with linear filtering would do.
// TODO: GLMakie also moves the dashes next to a joint so that the joint lies in a dash.
fn pattern_distance(along: f32, linewidth: f32) -> f32 {
    let n = i32(arrayLength(&pattern));
    let t = fract(along / (linewidth * u.pattern_len)) * f32(n) - 0.5;
    let i = i32(floor(t));
    let a = pattern[u32((i + n) % n)];
    let b = pattern[u32((i + 1 + n) % n)];
    return linewidth * mix(a, b, t - floor(t));
}

fn line_alpha(in: VsOut) -> f32 {
    if (neighbor_draws(in)) {
        return 0.0;
    }
    return coverage(in);
}

// How much of a pixel the segment covers, from 0 to 1. A line of width 0 covers nothing.
fn coverage(in: VsOut) -> f32 {
    let x = in.quad_sdf.x;
    let y = abs(in.quad_sdf.y);
    var dist: f32;
    if (x < 0.0) {
        if (in.join_caps.x > 0.5 || u.linecap == 2u) {
            // round join at interior polyline vertex or explicit round cap
            dist = length(vec2<f32>(-x, y));
        } else if (u.linecap == 1u) {
            // square cap
            dist = max(-x, y);
        } else {
            // butt
            dist = max(-x + in.halfwidth, y);
        }
    } else if (x > in.seg_len) {
        let dx = x - in.seg_len;
        if (in.join_caps.y > 0.5 || u.linecap == 2u) {
            dist = length(vec2<f32>(dx, y));
        } else if (u.linecap == 1u) {
            dist = max(dx, y);
        } else {
            dist = max(dx + in.halfwidth, y);
        }
    } else {
        dist = y;
    }
    // The distance to the edge of the line, negative inside it.
    var edge = dist - in.halfwidth;
    if (u.has_pattern != 0u) {
        edge = max(edge, pattern_distance(in.start_length + x, 2.0 * in.halfwidth));
    }
    let aa = 0.70710678;
    return in.weight * (1.0 - smoothstep(-aa, aa, edge));
}

// How far beyond the end of the segment each place lies, as a distance to the segment: round where the line
// goes on, and else as `linecap` says.
fn distance_past_end(beyond: vec4<f32>, y: vec4<f32>, joined: bool, halfwidth: f32) -> vec4<f32> {
    if (joined || u.linecap == 2u) {
        return sqrt(beyond * beyond + y * y);
    } else if (u.linecap == 1u) {
        return max(beyond, y);
    }
    return max(beyond + halfwidth, y);
}

// The samples of the pixel that the line covers: as many of the four as come nearest to its coverage, so
// its edge looks smooth, also if the line is thinner than a pixel. The other places keep showing what is
// behind the line, so it leaves no pale gap in another line.
fn covered_samples(in: VsOut) -> u32 {
    let to_right = dpdx(in.quad_sdf);
    let down = dpdy(in.quad_sdf);
    let count = round(4.0 * coverage(in));

    let x = in.quad_sdf.x + to_right.x * SAMPLES_X + down.x * SAMPLES_Y;
    let y = abs(in.quad_sdf.y + to_right.y * SAMPLES_X + down.y * SAMPLES_Y);
    var dist = select(y, distance_past_end(-x, y, in.join_caps.x > 0.5, in.halfwidth), x < vec4<f32>(0.0));
    dist = select(dist, distance_past_end(x - in.seg_len, y, in.join_caps.y > 0.5, in.halfwidth), x > vec4<f32>(in.seg_len));
    // The rank of each place, from 0 for the one nearest to the line. The small numbers decide between equal ones.
    dist += vec4<f32>(0.0, 1e-4, 2e-4, 3e-4);
    let zero = vec4<f32>(0.0);
    let one = vec4<f32>(1.0);
    let rank = select(zero, one, dist.yxxx < dist) + select(zero, one, dist.zzyy < dist) + select(zero, one, dist.wwwz < dist);
    return sample_mask(rank < vec4<f32>(count));
}

// The colour of an opaque line is never mixed with what is behind: then the graphics card would have to draw
// every hidden layer, which takes more than twice as long for a million points. Segments that join may both
// cover a place, because they have the same colour there.
@fragment
fn fs_opaque(in: VsOut) -> CoveredOut {
    var color = in.color;
    if (u.color_mode == 2u) {
        color = eval_cmap(color.x);
    }
    let samples = covered_samples(in);
    if (samples == 0u || color.a <= 0.0) {
        discard;
    }
    return CoveredOut(vec4<f32>(color.rgb, 1.0), samples);
}

struct OitOut {
    @location(0) accum: vec4<f32>,
    @location(1) reveal: vec4<f32>,
};

@fragment
fn fs_main(in: VsOut) -> CoveredOut {
    var a = 1.0;
    var samples = 0xfu;
    if (u.hard_edges != 0u) {
        samples = select(covered_samples(in), 0u, neighbor_draws(in));
    } else {
        a = line_alpha(in);
    }
    if (a <= 0.001 || samples == 0u) {
        discard;
    }
    var col = in.color;
    if (u.color_mode == 2u) {
        col = eval_cmap(col.x);
    }
    col.a *= a;
    if (col.a <= 0.0) {
        discard;
    }
    return CoveredOut(col, samples);
}

// The depth of the opaque plots, in the four samples of each pixel.
@group(1) @binding(0) var opaque_depth: texture_depth_multisampled_2d;
// Whether the plot is drawn over the plots before it, whatever their depth.
override overdraw: bool = false;

@fragment
fn fs_oit(in: VsOut) -> OitOut {
    let a = line_alpha(in);
    if (a <= 0.001) {
        discard;
    }
    var col = in.color;
    if (u.color_mode == 2u) {
        col = eval_cmap(col.x);
    }
    col.a *= a;
    if (col.a <= 0.001) {
        discard;
    }
    let z = clamp(select(in.clip_pos.z, u.flat_depth, u.first_layer != NO_LAYER), 0.0, 1.0);
    let w = clamp(col.a * max(1e-2, 3e3 * pow(1.0 - z, 3.0)), 1e-2, 3e3);
    let at = vec2<u32>(in.clip_pos.xy);
    let opaque_z = vec4<f32>(textureLoad(opaque_depth, at, 0), textureLoad(opaque_depth, at, 1), textureLoad(opaque_depth, at, 2), textureLoad(opaque_depth, at, 3));
    return OitOut(
        vec4<f32>(col.rgb * col.a * w, col.a * w),
        select(vec4<f32>(0.0), vec4<f32>(col.a), vec4<bool>(overdraw) | (vec4<f32>(in.clip_pos.z) <= opaque_z)),
    );
}

@fragment
fn fs_pick(in: VsOut) -> @location(0) vec2<u32> {
    let a = line_alpha(in);
    if (a <= 0.1) {
        discard;
    }
    return vec2<u32>(u.object_id, in.instance_id);
}

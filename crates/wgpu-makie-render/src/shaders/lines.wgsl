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
    @builtin(position) clip_pos: vec4<f32>,
    @location(0) quad_sdf: vec2<f32>,
    @location(1) halfwidth: f32,
    @location(2) seg_len: f32,
    @location(3) color: vec4<f32>,
    @location(4) @interpolate(flat) instance_id: u32,
    @location(5) clip_d0: vec4<f32>,
    @location(6) clip_d1: vec4<f32>,
    @location(7) @interpolate(flat) join_caps: vec2<f32>,
    // On the screen: the point before the segment and its first point, then its last point and the next one.
    @location(8) @interpolate(flat) before_start: vec4<f32>,
    @location(9) @interpolate(flat) end_after: vec4<f32>,
    // Whether to compare with the segment before and with the one after, and whether those two
    // join another segment at their far ends.
    @location(10) @interpolate(flat) neighbors: vec4<f32>,
    @location(11) pos_px: vec2<f32>,
    // The distance along the line to the first point of the segment, in pixels.
    @location(12) @interpolate(flat) start_length: f32,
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

@vertex
fn vs_main(@builtin(vertex_index) vid: u32, @builtin(instance_index) iid: u32) -> VsOut {
    var out: VsOut;
    let idx0 = select(iid, iid * 2u, u.is_segments != 0u);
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
        out.clip_d0 = vec4<f32>(1.0);
        out.clip_d1 = vec4<f32>(1.0);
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

    // Quad vertices: 6 vertices (2 triangles) per segment
    // vid: 0:(0,-1), 1:(1,-1), 2:(1,1), 3:(0,-1), 4:(1,1), 5:(0,1)
    var qx = 0.0;
    var qy = 0.0;
    switch vid {
        case 0u: { qx = 0.0; qy = -1.0; }
        case 1u: { qx = 1.0; qy = -1.0; }
        case 2u: { qx = 1.0; qy =  1.0; }
        case 3u: { qx = 0.0; qy = -1.0; }
        case 4u: { qx = 1.0; qy =  1.0; }
        default: { qx = 0.0; qy =  1.0; }
    }

    let w0_world = u.model * vec4<f32>(p0_raw, 1.0);
    let w1_world = u.model * vec4<f32>(p1_raw, 1.0);

    var c0 = to_clip(idx0);
    var c1 = to_clip(idx1);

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
    let lw_raw = select(u.uniform_linewidth, select(linewidths[point0], linewidths[point1], qx > 0.5), u.has_vertex_width != 0u);
    let lw_px = max(0.8, lw_raw * u.px_per_unit);
    let halfwidth = 0.5 * lw_px;
    let aa_pad = 1.0;
    let ext = halfwidth + aa_pad;

    let pos_px = mix(s0.xy, s1.xy, qx) + dir * ((qx * 2.0 - 1.0) * ext) + norm * (qy * ext);
    out.pos_px = pos_px;
    let z_ndc_gl = mix(s0.z, s1.z, qx) + u.depth_shift;
    let z_wgpu = z_ndc_gl * 0.5 + 0.5;
    let ndc_xy = (pos_px / (u.px_per_unit * u.resolution)) * 2.0 - 1.0;

    out.clip_pos = vec4<f32>(ndc_xy, z_wgpu, 1.0);
    out.quad_sdf = vec2<f32>(mix(-ext, seg_len + ext, qx), qy * ext);
    out.halfwidth = halfwidth;
    out.seg_len = seg_len;
    out.start_length = select(0.0, lengths[idx0], u.has_pattern != 0u && u.is_segments == 0u);
    let col0 = fetch_color(point0);
    let col1 = fetch_color(point1);
    out.color = mix(col0, col1, qx);
    out.instance_id = select(point0, point1, qx > 0.5);

    let w_pos = mix(w0_world.xyz, w1_world.xyz, qx);
    var cd0 = vec4<f32>(1.0);
    var cd1 = vec4<f32>(1.0);
    if (u.num_clip_planes > 0u) { cd0.x = dot(w_pos, u.clip_planes[0].xyz) - u.clip_planes[0].w; }
    if (u.num_clip_planes > 1u) { cd0.y = dot(w_pos, u.clip_planes[1].xyz) - u.clip_planes[1].w; }
    if (u.num_clip_planes > 2u) { cd0.z = dot(w_pos, u.clip_planes[2].xyz) - u.clip_planes[2].w; }
    if (u.num_clip_planes > 3u) { cd0.w = dot(w_pos, u.clip_planes[3].xyz) - u.clip_planes[3].w; }
    if (u.num_clip_planes > 4u) { cd1.x = dot(w_pos, u.clip_planes[4].xyz) - u.clip_planes[4].w; }
    if (u.num_clip_planes > 5u) { cd1.y = dot(w_pos, u.clip_planes[5].xyz) - u.clip_planes[5].w; }
    if (u.num_clip_planes > 6u) { cd1.z = dot(w_pos, u.clip_planes[6].xyz) - u.clip_planes[6].w; }
    if (u.num_clip_planes > 7u) { cd1.w = dot(w_pos, u.clip_planes[7].xyz) - u.clip_planes[7].w; }
    out.clip_d0 = cd0;
    out.clip_d1 = cd1;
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
    return 1.0 - smoothstep(-aa, aa, edge);
}

fn check_clip(in: VsOut) {
    if (u.num_clip_planes > 0u) {
        if (in.clip_d0.x < 0.0 || in.clip_d0.y < 0.0 || in.clip_d0.z < 0.0 || in.clip_d0.w < 0.0 ||
            in.clip_d1.x < 0.0 || in.clip_d1.y < 0.0 || in.clip_d1.z < 0.0 || in.clip_d1.w < 0.0) {
            discard;
        }
    }
}

struct OitOut {
    @location(0) accum: vec4<f32>,
    @location(1) reveal: vec4<f32>,
};

struct ColorOut {
    @location(0) color: vec4<f32>,
    // One bit for each of the 4 samples of the pixel: whether the fragment draws it.
    @builtin(sample_mask) samples: u32,
};

// The places of the 4 samples of a pixel, from its center, which WebGPU fixes.
const SAMPLE_PLACES = array<vec2<f32>, 4>(
    vec2<f32>(-0.125, -0.375), vec2<f32>(0.375, -0.125), vec2<f32>(-0.375, 0.125), vec2<f32>(0.125, 0.375),
);

// The samples of the pixel that lie in the line.
fn covered_samples(in: VsOut) -> u32 {
    let sdf_dx = dpdx(in.quad_sdf);
    let sdf_dy = dpdy(in.quad_sdf);
    let px_dx = dpdx(in.pos_px);
    let px_dy = dpdy(in.pos_px);
    var places = SAMPLE_PLACES;
    var covered = 0u;
    for (var i = 0u; i < 4u; i++) {
        let place = places[i];
        var at = in;
        at.quad_sdf += place.x * sdf_dx + place.y * sdf_dy;
        at.pos_px += place.x * px_dx + place.y * px_dy;
        covered |= select(0u, 1u << i, line_alpha(at) >= 0.5);
    }
    return covered;
}

@fragment
fn fs_main(in: VsOut) -> ColorOut {
    check_clip(in);
    var a = 1.0;
    var samples = 0xfu;
    if (u.hard_edges != 0u) {
        samples = covered_samples(in);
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
    return ColorOut(col, samples);
}

@fragment
fn fs_oit(in: VsOut) -> OitOut {
    check_clip(in);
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
    let z = clamp(in.clip_pos.z, 0.0, 1.0);
    let w = clamp(col.a * max(1e-2, 3e3 * pow(1.0 - z, 3.0)), 1e-2, 3e3);
    return OitOut(
        vec4<f32>(col.rgb * col.a * w, col.a * w),
        vec4<f32>(col.a, col.a, col.a, col.a),
    );
}

@fragment
fn fs_pick(in: VsOut) -> @location(0) vec2<u32> {
    check_clip(in);
    let a = line_alpha(in);
    if (a <= 0.1) {
        discard;
    }
    return vec2<u32>(u.object_id, in.instance_id);
}

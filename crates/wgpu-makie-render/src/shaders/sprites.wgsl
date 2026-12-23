// Instanced SDF sprite shader for Makie Scatter and Text primitives.

struct Uniforms {
    proj_view: mat4x4<f32>,
    preprojection: mat4x4<f32>,
    model: mat4x4<f32>,
    uniform_color: vec4<f32>,
    uniform_strokecolor: vec4<f32>,
    glowcolor: vec4<f32>,
    lowclip_color: vec4<f32>,
    highclip_color: vec4<f32>,
    nan_color: vec4<f32>,
    clip_planes: array<vec4<f32>, 8>,
    f32c_scale: vec3<f32>,
    atlas_size: f32,
    resolution: vec2<f32>,
    colorrange: vec2<f32>,
    uniform_quad_scale: vec2<f32>,
    uniform_quad_offset: vec2<f32>,
    uniform_marker_offset: vec4<f32>,
    uniform_rotation: vec4<f32>,
    uniform_sdf_uv: vec4<f32>,
    px_per_unit: f32,
    depth_shift: f32,
    strokewidth: f32,
    glowwidth: f32,
    sdf_shape: u32,
    hard_edges: u32,        // 1 = each sample of a pixel is in the marker or outside it
    transform_marker: u32,
    color_mode: u32,        // 0=uniform, 1=per-instance RGBA, 2=per-instance scalar+cmap, 3=a picture
    stroke_color_mode: u32, // 0=uniform, 1=per-instance RGBA
    has_quad_scale_buf: u32,
    has_quad_offset_buf: u32,
    has_marker_offset_buf: u32,
    has_rotation_buf: u32,
    has_sdf_uv_buf: u32,
    num_clip_planes: u32,
    object_id: u32,
    // The layer of the first piece, or NO_LAYER, and then the depth that the plot has without layers.
    first_layer: u32,
    flat_depth: f32,
    _pad0: u32,
    _pad1: u32,
};

struct SpriteAttrs {
    quad_scale_offset: vec4<f32>, // xy = quad_scale, zw = quad_offset
    marker_offset: vec4<f32>,
    rotation: vec4<f32>,
    sdf_uv: vec4<f32>,
    strokecolor: vec4<f32>,
};

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> positions: array<vec4<f32>>;
@group(0) @binding(2) var<storage, read> colors: array<vec4<f32>>;
@group(0) @binding(3) var<storage, read> scalar_colors: array<f32>;
@group(0) @binding(4) var<storage, read> attrs: array<SpriteAttrs>;
// `atlas.rs` describes the atlas. Each number holds two distances.
@group(0) @binding(6) var<storage, read> atlas: array<u32>;
// The colormap, or the picture that the markers show.
@group(0) @binding(8) var<storage, read> colormap: Picture;

struct VsOut {
    // `cull.rs` may draw the depth first and then the colour, and both have to give a point the same depth.
    @builtin(position) @invariant clip_pos: vec4<f32>,
    @location(0) uv: vec2<f32>,
    @location(1) uvscale: f32,
    @location(2) distancefield_scale: f32,
    @location(3) sdf_uv: vec4<f32>,
    // The colours, each packed into one number: passing eight took a fifth of the time of a large plot.
    @location(4) @interpolate(flat) color: u32,
    @location(5) @interpolate(flat) strokecolor: u32,
    @location(6) sprite_scale: vec2<f32>,
    @location(7) @interpolate(flat) instance_id: u32,
};

fn qmat(q: vec4<f32>) -> mat4x4<f32> {
    let x2 = q.x * 2.0; let y2 = q.y * 2.0; let z2 = q.z * 2.0;
    let xx = q.x * x2; let yy = q.y * y2; let zz = q.z * z2;
    let xy = q.x * y2; let xz = q.x * z2; let yz = q.y * z2;
    let wx = q.w * x2; let wy = q.w * y2; let wz = q.w * z2;
    return mat4x4<f32>(
        vec4<f32>(1.0 - (yy + zz), xy + wz, xz - wy, 0.0),
        vec4<f32>(xy - wz, 1.0 - (xx + zz), yz + wx, 0.0),
        vec4<f32>(xz + wy, yz - wx, 1.0 - (xx + yy), 0.0),
        vec4<f32>(0.0, 0.0, 0.0, 1.0),
    );
}

fn det2(m: mat2x2<f32>) -> f32 {
    return m[0][0] * m[1][1] - m[0][1] * m[1][0];
}

// The square that a point is drawn in, at one of its corners.
struct Corner {
    clip_pos: vec4<f32>,
    uv: vec2<f32>,
    uvscale: f32,
    sprite_scale: vec2<f32>,
    visible: bool,
};

// From the directions of a marker to clip space.
fn marker_transform(rot: vec4<f32>) -> mat4x4<f32> {
    if (u.transform_marker != 0u) {
        return u.proj_view * qmat(rot) * u.model;
    }
    return u.proj_view * qmat(rot);
}

// The centre of the marker of the point `p`, in clip space.
fn sprite_centre(p: vec3<f32>, qs: vec2<f32>, qo: vec2<f32>, mo: vec3<f32>, rot: vec4<f32>) -> vec4<f32> {
    var marker_offset = u.f32c_scale * mo;
    if (u.transform_marker != 0u) {
        marker_offset = mat3x3<f32>(u.model[0].xyz, u.model[1].xyz, u.model[2].xyz) * marker_offset;
    }
    let pre = u.preprojection * (u.model * vec4<f32>(p, 1.0));
    let bbox_centre = u.f32c_scale.xy * (qo + 0.5 * qs);
    return u.proj_view * vec4<f32>(pre.xyz / pre.w + marker_offset, 1.0) + marker_transform(rot) * vec4<f32>(bbox_centre, 0.0, 0.0);
}

// Whether a clip plane cuts off the point `p`.
fn is_clipped(p: vec3<f32>) -> bool {
    let world = (u.model * vec4<f32>(p, 1.0)).xyz;
    for (var k = 0u; k < u.num_clip_planes; k++) {
        if (dot(world, u.clip_planes[k].xyz) < u.clip_planes[k].w) { return true; }
    }
    return false;
}

fn sprite_corner(vid: u32, src_idx: u32, qs: vec2<f32>, qo: vec2<f32>, mo: vec3<f32>, rot: vec4<f32>) -> Corner {
    var out: Corner;
    out.clip_pos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
    let p_raw = positions[src_idx].xyz;
    if (!all(p_raw == p_raw) || abs(p_raw.x) > 1e30 || abs(p_raw.y) > 1e30 || abs(p_raw.z) > 1e30) {
        return out;
    }
    // A clip plane keeps the whole marker of a point or leaves it out.
    if (is_clipped(p_raw)) {
        return out;
    }

    // The corners of a triangle strip: top left, bottom left, top right, bottom right.
    let side = vec2<f32>(f32(vid >> 1u), f32(1u - (vid & 1u)));
    let local_pos = side - vec2<f32>(0.5);
    let base_uv = vec2<f32>(side.x, 1.0 - side.y);

    let ms = u.f32c_scale.xy * qs;
    let bbox_radius = 0.5 * ms;
    if (abs(bbox_radius.x) < 1e-9 || abs(bbox_radius.y) < 1e-9) {
        return out;
    }

    let trans = marker_transform(rot);
    let vclip = sprite_centre(p_raw, qs, qo, mo, rot);

    let d_ndc_d_clip = mat4x4<f32>(
        vec4<f32>(1.0 / vclip.w, 0.0, 0.0, 0.0),
        vec4<f32>(0.0, 1.0 / vclip.w, 0.0, 0.0),
        vec4<f32>(0.0, 0.0, 1.0 / vclip.w, 0.0),
        vec4<f32>(-vclip.xyz / (vclip.w * vclip.w), 0.0),
    );
    let d_mat = d_ndc_d_clip * trans;
    let scale_xy = 0.5 * u.px_per_unit * u.resolution;
    let dxyv_dxys = mat2x2<f32>(
        vec2<f32>(scale_xy.x * d_mat[0].x, scale_xy.y * d_mat[0].y),
        vec2<f32>(scale_xy.x * d_mat[1].x, scale_xy.y * d_mat[1].y),
    );
    let viewport_from_sprite_scale = max(sqrt(abs(det2(dxyv_dxys))), 1e-6);

    let ppu = u.px_per_unit;
    let bbox_buf = (0.8 + max(0.0, u.strokewidth * ppu) + max(0.0, u.glowwidth * ppu)) / viewport_from_sprite_scale;
    let padded_bbox_size = bbox_radius + sign(bbox_radius) * bbox_buf;

    let quad_vertex = trans * vec4<f32>(2.0 * padded_bbox_size * local_pos, 0.0, 0.0);
    var final_clip = vclip + quad_vertex;
    final_clip.z = picture_depth(final_clip.z, final_clip.w, u.depth_shift);
    if (u.first_layer != NO_LAYER) {
        final_clip.z = layer_depth(u.first_layer + src_idx) * final_clip.w;
    }

    out.clip_pos = final_clip;
    out.uv = vec2<f32>(0.5) + (base_uv - vec2<f32>(0.5)) * (padded_bbox_size / bbox_radius);
    out.uvscale = viewport_from_sprite_scale * min(abs(ms.x), abs(ms.y));
    out.sprite_scale = ms;
    out.visible = true;
    return out;
}

fn point_color(src_idx: u32) -> vec4<f32> {
    if (u.color_mode == 1u) {
        return colors[src_idx];
    } else if (u.color_mode == 2u) {
        return eval_cmap(scalar_colors[src_idx]);
    }
    return u.uniform_color;
}

// The marker of a point: its size, the corner of its square, its offset, its rotation and its place in the atlas.
struct Marker {
    size: vec2<f32>,
    corner: vec2<f32>,
    offset: vec3<f32>,
    rotation: vec4<f32>,
    sdf_uv: vec4<f32>,
};

// `attrs` holds one record for each point, or a single one when no point has its own.
fn attrs_of(piece: u32) -> SpriteAttrs {
    return attrs[min(piece, arrayLength(&attrs) - 1u)];
}

fn marker_of(piece: u32) -> Marker {
    let own = attrs_of(piece);
    return Marker(
        select(u.uniform_quad_scale, own.quad_scale_offset.xy, u.has_quad_scale_buf != 0u),
        select(u.uniform_quad_offset, own.quad_scale_offset.zw, u.has_quad_offset_buf != 0u),
        select(u.uniform_marker_offset.xyz, own.marker_offset.xyz, u.has_marker_offset_buf != 0u),
        select(u.uniform_rotation, own.rotation, u.has_rotation_buf != 0u),
        select(u.uniform_sdf_uv, own.sdf_uv, u.has_sdf_uv_buf != 0u),
    );
}

// `piece` is the index of a point.
@vertex
fn vs_main(@builtin(vertex_index) vid: u32, @location(0) piece: u32) -> VsOut {
    var out: VsOut;
    let marker = marker_of(piece);
    let suv = marker.sdf_uv;
    let corner = sprite_corner(vid, piece, marker.size, marker.corner, marker.offset, marker.rotation);
    out.clip_pos = corner.clip_pos;
    if (!corner.visible) {
        return out;
    }
    out.uvscale = corner.uvscale;
    let pixsize_x = max((suv.z - suv.x) * u.atlas_size, 1e-4);
    out.distancefield_scale = -1.0 / pixsize_x;
    out.color = pack4x8unorm(point_color(piece));
    out.strokecolor = pack4x8unorm(select(u.uniform_strokecolor, attrs_of(piece).strokecolor, u.stroke_color_mode != 0u));
    out.sdf_uv = suv;
    out.uv = corner.uv;
    out.sprite_scale = corner.sprite_scale;
    out.instance_id = piece;
    return out;
}

fn aastep(t1: f32, dist: f32, aa: f32) -> f32 {
    return smoothstep(t1 - aa, t1 + aa, dist);
}

fn aastep2(t1: f32, t2: f32, dist: f32, aa: f32) -> f32 {
    return smoothstep(t1 - aa, t1 + aa, dist) - smoothstep(t2 - aa, t2 + aa, dist);
}

fn sdf_circle(uv: vec2<f32>) -> f32 {
    return 0.5 - length(uv - vec2<f32>(0.5));
}

fn sdf_rectangle(uv: vec2<f32>, scale: vec2<f32>) -> f32 {
    let s = scale / max(min(abs(scale.x), abs(scale.y)), 1e-6);
    let d = s * max(-uv, uv - vec2<f32>(1.0));
    return -(length(max(vec2<f32>(0.0), d)) + min(0.0, max(d.x, d.y)));
}

fn sdf_rounded_rectangle(uv: vec2<f32>) -> f32 {
    let tl = vec2<f32>(0.2);
    let br = vec2<f32>(0.8);
    let d = max(tl - uv, uv - br);
    return -(length(max(vec2<f32>(0.0), d)) + min(0.0, max(d.x, d.y)) - tl.x);
}

fn sdf_triangle(uv: vec2<f32>) -> f32 {
    let p = uv - vec2<f32>(0.5);
    let m_sqrt_2 = 1.4142135;
    let x = m_sqrt_2 * (p.x - p.y);
    let y = m_sqrt_2 * (p.x + p.y);
    let r1 = max(abs(x), abs(y)) - 1.0 / (2.0 * m_sqrt_2);
    return -max(r1, p.y);
}

// Newton's method finds the nearest point of the ellipse, as in GLMakie and https://iquilezles.org/articles/ellipsedist.
fn sdf_ellipse(uv: vec2<f32>, scale: vec2<f32>) -> f32 {
    let size = abs(scale) / max(min(abs(scale.x), abs(scale.y)), 1e-6);
    let p = size * abs(uv - vec2<f32>(0.5));
    let radii = 0.5 * size;
    let q = radii * (p - radii);
    var turn = normalize(select(vec2<f32>(1.0, 0.01), vec2<f32>(0.01, 1.0), q.x < q.y));
    for (var step = 0; step < 5; step++) {
        let on = radii * turn;
        let along = radii * vec2<f32>(-turn.y, turn.x);
        let a = dot(p - on, along);
        let c = dot(p - on, on) + dot(along, along);
        let b = sqrt(max(c * c - a * a, 0.0));
        turn = vec2<f32>(turn.x * b - turn.y * a, turn.y * b + turn.x * a) / c;
    }
    let distance = length(p - radii * turn);
    return select(distance, -distance, dot(p / radii, p / radii) > 1.0);
}

// The distance from `uv` to the edge of the marker, positive inside, for the shapes that need no atlas.
fn shape_distance(uv: vec2<f32>, scale: vec2<f32>) -> f32 {
    if (u.sdf_shape == 0u) {
        return sdf_circle(uv);
    } else if (u.sdf_shape == 1u) {
        return sdf_rectangle(uv, scale);
    } else if (u.sdf_shape == 2u) {
        return sdf_rounded_rectangle(uv);
    } else if (u.sdf_shape == 5u) {
        return sdf_ellipse(uv, scale);
    }
    return sdf_triangle(uv);
}

fn atlas_distance(x: u32, y: u32) -> f32 {
    let at = y * u32(u.atlas_size) + x;
    return unpack2x16float(atlas[at / 2u])[at % 2u];
}

// The distance at `uv` in the atlas, mixed from the four nearest ones.
fn sample_sdf(uv: vec2<f32>) -> f32 {
    let p = clamp(uv * u.atlas_size - 0.5, vec2<f32>(0.0), vec2<f32>(u.atlas_size - 1.0));
    let low = vec2<u32>(p);
    let high = min(low + 1u, vec2<u32>(u32(u.atlas_size) - 1u));
    let f = p - vec2<f32>(low);
    return mix(
        mix(atlas_distance(low.x, low.y), atlas_distance(high.x, low.y), f.x),
        mix(atlas_distance(low.x, high.y), atlas_distance(high.x, high.y), f.x),
        f.y,
    );
}

// The color at `uv` in the picture that the markers show, mixed from the four nearest ones.
fn picture_color(uv: vec2<f32>) -> vec4<f32> {
    let width = max(colormap.width, 1u);
    let last = vec2<u32>(width, max(arrayLength(&colormap.texels) / width, 1u)) - 1u;
    let p = clamp(uv * vec2<f32>(last + 1u) - 0.5, vec2<f32>(0.0), vec2<f32>(last));
    let low = vec2<u32>(p);
    let high = min(low + 1u, last);
    let f = p - vec2<f32>(low);
    return mix(
        mix(unpack4x8unorm(colormap.texels[low.y * width + low.x]), unpack4x8unorm(colormap.texels[low.y * width + high.x]), f.x),
        mix(unpack4x8unorm(colormap.texels[high.y * width + low.x]), unpack4x8unorm(colormap.texels[high.y * width + high.x]), f.x),
        f.y,
    );
}

// How far `uv` lies inside the shape of a marker, in pixels, and negative outside. The stroke isn't part of
// the shape. `ms` is the size of the marker, and `sdf_uv` its place in the atlas.
fn inside_shape(uv: vec2<f32>, ms: vec2<f32>, uvscale: f32, sdf_uv: vec4<f32>) -> f32 {
    if (u.sdf_shape == 3u) {
        let in_marker = clamp(uv, vec2<f32>(0.0), vec2<f32>(1.0));
        let distance = -sample_sdf(mix(sdf_uv.xy, sdf_uv.zw, in_marker)) / max((sdf_uv.z - sdf_uv.x) * u.atlas_size, 1e-4);
        return (distance - length(uv - in_marker)) * uvscale;
    }
    return shape_distance(uv, ms) * uvscale;
}

// `inside_shape` at the four places of the pixel whose centre is at `uv`.
fn inside_shape_4(uv: vec2<f32>, uv_dx: vec2<f32>, uv_dy: vec2<f32>, ms: vec2<f32>, uvscale: f32, sdf_uv: vec4<f32>) -> vec4<f32> {
    let x = uv.x + uv_dx.x * SAMPLES_X + uv_dy.x * SAMPLES_Y;
    let y = uv.y + uv_dx.y * SAMPLES_X + uv_dy.y * SAMPLES_Y;
    if (u.sdf_shape == 0u) {
        let dx = x - 0.5;
        let dy = y - 0.5;
        return (0.5 - sqrt(dx * dx + dy * dy)) * uvscale;
    }
    return vec4<f32>(
        inside_shape(vec2<f32>(x.x, y.x), ms, uvscale, sdf_uv),
        inside_shape(vec2<f32>(x.y, y.y), ms, uvscale, sdf_uv),
        inside_shape(vec2<f32>(x.z, y.z), ms, uvscale, sdf_uv),
        inside_shape(vec2<f32>(x.w, y.w), ms, uvscale, sdf_uv),
    );
}

// The color of the pixel. `uv_dx` and `uv_dy` are the changes of `in.uv` from one pixel to the next. The alpha
// falls to 0 across the edge of the marker, unless `hard_edges`: then it is the color of the marker or its
// stroke, and `covered_samples` gives the edge.
fn sprite_color(in: VsOut, uv_dx: vec2<f32>, uv_dy: vec2<f32>, hard_edges: bool) -> vec4<f32> {
    let tex_uv = mix(in.sdf_uv.xy, in.sdf_uv.zw, clamp(in.uv, vec2<f32>(0.0), vec2<f32>(1.0)));

    var sd: f32 = 0.0;
    var aa_radius: f32 = 0.70710678;

    if (u.sdf_shape == 3u) {
        let center_sd = in.distancefield_scale * sample_sdf(tex_uv);
        let uv1x = mix(in.sdf_uv.xy, in.sdf_uv.zw, clamp(in.uv + 0.5 * uv_dx, vec2<f32>(0.0), vec2<f32>(1.0)));
        let uv0x = mix(in.sdf_uv.xy, in.sdf_uv.zw, clamp(in.uv - 0.5 * uv_dx, vec2<f32>(0.0), vec2<f32>(1.0)));
        let dx1 = in.distancefield_scale * sample_sdf(uv1x) - center_sd;
        let dx2 = center_sd - in.distancefield_scale * sample_sdf(uv0x);
        let sqx = 2.0 * max(dx1 * dx1, dx2 * dx2);

        let uv1y = mix(in.sdf_uv.xy, in.sdf_uv.zw, clamp(in.uv + 0.5 * uv_dy, vec2<f32>(0.0), vec2<f32>(1.0)));
        let uv0y = mix(in.sdf_uv.xy, in.sdf_uv.zw, clamp(in.uv - 0.5 * uv_dy, vec2<f32>(0.0), vec2<f32>(1.0)));
        let dy1 = in.distancefield_scale * sample_sdf(uv1y) - center_sd;
        let dy2 = center_sd - in.distancefield_scale * sample_sdf(uv0y);
        let sqy = 2.0 * max(dy1 * dy1, dy2 * dy2);

        aa_radius = max(in.uvscale * 0.70710678 * 1.4142135 * sqrt(sqx + sqy), 0.70710678);
        sd = center_sd;
        if (u.strokewidth > 0.0 || u.glowwidth > 0.0) {
            let bufuv = in.uv - clamp(in.uv, vec2<f32>(0.0), vec2<f32>(1.0));
            sd -= length(bufuv);
        }
    } else {
        sd = shape_distance(in.uv, in.sprite_scale);
    }

    sd *= in.uvscale;
    let sw = u.strokewidth * u.px_per_unit;
    let inside_start = max(-sw, 0.0);
    let inside = aastep(inside_start, sd, aa_radius);

    let strokecolor = unpack4x8unorm(in.strokecolor);
    var color = unpack4x8unorm(in.color);
    if (u.color_mode == 3u) {
        color = picture_color(tex_uv.yx);
    }
    if (hard_edges) {
        let fill = select(color, strokecolor, sw != 0.0 && color.a <= 0.001);
        return select(fill, mix(strokecolor, fill, inside), sw != 0.0);
    }

    var final_color = color;
    final_color.a *= inside;

    if (sw != 0.0) {
        let lo = min(-sw, 0.0);
        let hi = max(-sw, 0.0);
        let t = aastep2(lo, hi, sd, aa_radius);
        let bg = mix(final_color, vec4<f32>(strokecolor.rgb, 0.0), f32(sd < 0.5 * (-sw)));
        final_color = mix(bg, strokecolor, t);
    }

    let gw = u.glowwidth * u.px_per_unit;
    if (gw > 0.0) {
        let outside = (abs(sd) - sw) / gw;
        let g_alpha = clamp(1.0 - outside, 0.0, 1.0);
        let g_inside = aastep(-sw, sd, aa_radius);
        final_color = mix(vec4<f32>(u.glowcolor.rgb, u.glowcolor.a * g_alpha), final_color, g_inside);
    }

    return final_color;
}

struct OitOut {
    @location(0) accum: vec4<f32>,
    @location(1) reveal: vec4<f32>,
};

// The samples of the pixel that lie in the marker or in its stroke. A marker without a color is a
// hole inside its stroke.
fn covered_samples(in: VsOut) -> u32 {
    let stroke = u.strokewidth * u.px_per_unit;
    let inside = inside_shape_4(in.uv, dpdx(in.uv), dpdy(in.uv), in.sprite_scale, in.uvscale, in.sdf_uv);
    let hole = select(1e30, max(-stroke, 0.0), unpack4x8unorm(in.color).a <= 0.001);
    return sample_mask((inside >= vec4<f32>(-max(stroke, 0.0))) & (inside < vec4<f32>(hole)));
}

@fragment
fn fs_main(in: VsOut) -> CoveredOut {
    let hard = u.hard_edges != 0u;
    let col = sprite_color(in, dpdx(in.uv), dpdy(in.uv), hard);
    var samples = 0xfu;
    if (hard) {
        samples = covered_samples(in);
    }
    if (col.a <= 0.001 || samples == 0u) {
        discard;
    }
    return CoveredOut(col, samples);
}

@fragment
fn fs_opaque(in: VsOut) -> CoveredOut {
    let fill = unpack4x8unorm(in.color);
    // The stroke lies outside the shape, or inside it if its width is negative.
    let stroke = u.strokewidth * u.px_per_unit;
    let inside = inside_shape_4(in.uv, dpdx(in.uv), dpdy(in.uv), in.sprite_scale, in.uvscale, in.sdf_uv);
    // A marker without a colour is a hole inside its stroke.
    let hole = select(1e30, max(-stroke, 0.0), fill.a <= 0.0);
    let covers = (inside > vec4<f32>(-max(stroke, 0.0))) & (inside < vec4<f32>(hole));
    if (!any(covers)) {
        discard;
    }
    let one = select(vec4<f32>(0.0), vec4<f32>(1.0), covers);
    let on_stroke = select(vec4<f32>(0.0), one, inside < vec4<f32>(max(-stroke, 0.0)));
    let color = mix(fill.rgb, unpack4x8unorm(in.strokecolor).rgb, dot(on_stroke, vec4<f32>(1.0)) / dot(one, vec4<f32>(1.0)));
    return CoveredOut(vec4<f32>(color, 1.0), sample_mask(covers));
}

// The depth of the opaque plots, in the four samples of each pixel.
@group(1) @binding(0) var opaque_depth: texture_depth_multisampled_2d;
// Whether the plot is drawn over the plots before it, whatever their depth.
override overdraw: bool = false;

@fragment
fn fs_oit(in: VsOut) -> OitOut {
    let col = sprite_color(in, dpdx(in.uv), dpdy(in.uv), false);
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
    let col = sprite_color(in, dpdx(in.uv), dpdy(in.uv), false);
    if (col.a <= 0.1) {
        discard;
    }
    return vec2<u32>(u.object_id, in.instance_id);
}

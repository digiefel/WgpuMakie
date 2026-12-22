// Instanced 3D mesh scatter shader.

struct Uniforms {
    proj_view: mat4x4<f32>,
    model: mat4x4<f32>,
    uniform_color: vec4<f32>,
    lowclip_color: vec4<f32>,
    highclip_color: vec4<f32>,
    nan_color: vec4<f32>,
    clip_planes: array<vec4<f32>, 8>,
    dir_light_dirs: array<vec4<f32>, 4>,
    dir_light_colors: array<vec4<f32>, 4>,
    point_light_pos: array<vec4<f32>, 4>,
    point_light_colors: array<vec4<f32>, 4>,
    eyeposition: vec3<f32>,
    depth_shift: f32,
    ambient: vec3<f32>,
    shading: u32,
    diffuse: vec3<f32>,
    shininess: f32,
    specular: vec3<f32>,
    backlight: f32,
    f32c_scale: vec3<f32>,
    transform_marker: u32,
    uniform_scale: vec3<f32>,
    has_scale_buf: u32,
    uniform_rotation: vec4<f32>,
    colorrange: vec2<f32>,
    color_mode: u32,
    has_rot_buf: u32,
    num_clip_planes: u32,
    object_id: u32,
    num_dir_lights: u32,
    num_point_lights: u32,
};

@group(0) @binding(0) var<uniform> u: Uniforms;
@group(0) @binding(1) var<storage, read> inst_pos: array<vec4<f32>>;
@group(0) @binding(2) var<storage, read> inst_scales: array<vec4<f32>>;
@group(0) @binding(3) var<storage, read> inst_rots: array<vec4<f32>>;
@group(0) @binding(4) var<storage, read> colors: array<vec4<f32>>;
@group(0) @binding(5) var<storage, read> scalar_colors: array<f32>;
@group(0) @binding(6) var cmap_tex: texture_2d<f32>;
@group(0) @binding(7) var cmap_samp: sampler;

struct VsIn {
    @location(0) position: vec3<f32>,
    @location(1) normal: vec3<f32>,
    @location(2) uv: vec2<f32>,
    // The index of the point whose mesh this is.
    @location(3) piece: u32,
};

struct VsOut {
    // `cull.rs` may draw the depth first and then the colour, and both have to give a point the same depth.
    @builtin(position) @invariant clip_pos: vec4<f32>,
    @location(0) normal: vec3<f32>,
    @location(1) world_pos: vec3<f32>,
    @location(2) @interpolate(flat) color: u32,
    @location(3) @interpolate(flat) instance_id: u32,
};

struct OitOut {
    @location(0) accum: vec4<f32>,
    @location(1) reveal: vec4<f32>,
};

fn qmul(q: vec4<f32>, v: vec3<f32>) -> vec3<f32> {
    return v + 2.0 * cross(q.xyz, cross(q.xyz, v) + q.w * v);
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

fn scale_of(piece: u32) -> vec3<f32> {
    return select(u.uniform_scale, inst_scales[piece].xyz, u.has_scale_buf != 0u);
}

fn rotation_of(piece: u32) -> vec4<f32> {
    return select(u.uniform_rotation, inst_rots[piece], u.has_rot_buf != 0u);
}

// Where the point `p` of the mesh lies, for the mesh of the point `piece`.
fn mesh_point(piece: u32, p: vec3<f32>) -> vec4<f32> {
    let moved = qmul(rotation_of(piece), scale_of(piece) * p) * u.f32c_scale;
    let centre = inst_pos[piece].xyz;
    if (u.transform_marker != 0u) {
        return u.model * vec4<f32>(centre + moved, 1.0);
    }
    return u.model * vec4<f32>(centre, 1.0) + vec4<f32>(moved, 0.0);
}

fn clip_of(world: vec4<f32>) -> vec4<f32> {
    var clip = u.proj_view * world;
    clip.z = picture_depth(clip.z, clip.w, u.depth_shift);
    return clip;
}

@vertex
fn vs_main(in: VsIn) -> VsOut {
    var out: VsOut;
    let sc = scale_of(in.piece);
    let safe_sc = select(vec3<f32>(1e-6), sc, abs(sc) > vec3<f32>(1e-6));
    var n = qmul(rotation_of(in.piece), in.normal / safe_sc) / max(u.f32c_scale, vec3<f32>(1e-6));
    if (u.transform_marker != 0u) {
        n = (mat3x3<f32>(u.model[0].xyz, u.model[1].xyz, u.model[2].xyz)) * n;
    }
    let pos_world = mesh_point(in.piece, in.position);
    out.clip_pos = clip_of(pos_world);
    out.normal = n;
    out.world_pos = pos_world.xyz / pos_world.w;
    out.instance_id = in.piece;

    var color = u.uniform_color;
    if (u.color_mode == 1u) {
        color = colors[in.piece];
    } else if (u.color_mode == 2u) {
        color = eval_cmap(scalar_colors[in.piece]);
    }
    out.color = pack4x8unorm(color);
    // A marker without a colour, such as one for a missing value, goes outside the picture.
    if (color.a <= 0.0) {
        out.clip_pos = vec4<f32>(2.0, 2.0, 2.0, 1.0);
    }
    return out;
}

fn smooth_zero_max(x: f32) -> f32 {
    let c = 0.00390625;
    let xswap = 0.6406707120152759;
    let yswap = 0.20508383900190955;
    let shift = 1.0 + xswap - yswap;
    var pow8 = x + shift;
    pow8 = pow8 * pow8;
    pow8 = pow8 * pow8;
    pow8 = pow8 * pow8;
    return select(x, c * pow8, x < yswap);
}

fn eval_light(n: vec3<f32>, v: vec3<f32>, l: vec3<f32>, lcol: vec3<f32>, base_col: vec3<f32>) -> vec3<f32> {
    let diff = smooth_zero_max(dot(l, -n)) + u.backlight * smooth_zero_max(dot(l, n));
    let h = normalize(l + v);
    var spec = pow(max(dot(h, -n), 0.0), max(u.shininess, 1.0)) +
               u.backlight * pow(max(dot(h, n), 0.0), max(u.shininess, 1.0));
    if (diff <= 0.0) {
        spec = 0.0;
    }
    return lcol * (u.diffuse * diff * base_col + u.specular * spec);
}

fn shade_color(base: vec3<f32>, world_pos: vec3<f32>, raw_normal: vec3<f32>) -> vec3<f32> {
    if (u.shading == 0u) {
        return base;
    }
    let n_len = length(raw_normal);
    if (n_len <= 1e-6) {
        return base;
    }
    let n = raw_normal / n_len;
    let v = normalize(world_pos - u.eyeposition);
    var rgb = u.ambient * base;
    let n_dir = min(u.num_dir_lights, 4u);
    for (var i = 0u; i < n_dir; i += 1u) {
        let l = normalize(u.dir_light_dirs[i].xyz);
        rgb += eval_light(n, v, l, u.dir_light_colors[i].rgb, base);
    }
    let n_pt = min(u.num_point_lights, 4u);
    for (var i = 0u; i < n_pt; i += 1u) {
        let lp = u.point_light_pos[i];
        let lc = u.point_light_colors[i];
        let to_frag = world_pos - lp.xyz;
        let dist = length(to_frag);
        let l = select(vec3<f32>(0.0, 0.0, 1.0), to_frag / dist, dist > 1e-5);
        let att = 1.0 / max(1.0 + lp.w * dist + lc.w * dist * dist, 1e-4);
        rgb += eval_light(n, v, l, lc.rgb * att, base);
    }
    return rgb;
}

// Leave out the pixel if a clip plane cuts off its point of the mesh. The point comes from `world_pos`,
// because each value more that a triangle passes to its pixels costs time.
fn check_clip(world_pos: vec3<f32>) {
    for (var k = 0u; k < u.num_clip_planes; k++) {
        if (dot(world_pos, u.clip_planes[k].xyz) < u.clip_planes[k].w) { discard; }
    }
}

@fragment
fn fs_main(in: VsOut) -> @location(0) vec4<f32> {
    check_clip(in.world_pos);
    let color = unpack4x8unorm(in.color);
    let rgb = shade_color(color.rgb, in.world_pos, in.normal);
    return vec4<f32>(rgb, color.a);
}

// For opaque plots without clip planes. This shader never leaves out a pixel, so the graphics card can
// find the nearest triangle of each pixel first and shade only that one.
@fragment
fn fs_opaque(in: VsOut) -> @location(0) vec4<f32> {
    return vec4<f32>(shade_color(unpack4x8unorm(in.color).rgb, in.world_pos, in.normal), 1.0);
}

@fragment
fn fs_oit(in: VsOut) -> OitOut {
    check_clip(in.world_pos);
    let color = unpack4x8unorm(in.color);
    if (color.a <= 0.001) {
        discard;
    }
    let rgb = shade_color(color.rgb, in.world_pos, in.normal);
    let a = color.a;
    let z = clamp(in.clip_pos.z, 0.0, 1.0);
    let w = clamp(a * max(1e-2, 3e3 * pow(1.0 - z, 3.0)), 1e-2, 3e3);
    return OitOut(
        vec4<f32>(rgb * a * w, a * w),
        vec4<f32>(a, a, a, a),
    );
}

@fragment
fn fs_pick(in: VsOut) -> @location(0) vec2<u32> {
    check_clip(in.world_pos);
    let color = unpack4x8unorm(in.color);
    if (color.a <= 0.1) {
        discard;
    }
    return vec2<u32>(u.object_id, in.instance_id);
}

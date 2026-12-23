//! GPU buffer/texture helpers and cached per-plot GPU upload state.

use crate::uniforms::{MeshScatterVertex, MeshVertex, SpriteAttrs};
use std::collections::HashMap;
use wgpu_makie_proto::{
    BufferDType, ColorSource, ColormapData, LinesData, MeshData, MeshScatterData, PrimitiveKind,
    ScalarOrBuffer, ScatterData, TextData, TypedBuffer, VolumeData, VoxelsData,
};
use wgpu_makie_scene::{LineView, PlotEntry};

// The size of a buffer that holds `data`, whose length is a multiple of 4 bytes.
fn buffer_size(data: &[u8]) -> u64 {
    data.len().max(16) as u64
}

/// Write `data` into the buffer of a plot, if it was made for as many bytes. Returns whether it was. The
/// buffer `dummy` belongs to all plots, so nothing writes into it.
pub fn refill(queue: &wgpu::Queue, dummy: &wgpu::Buffer, buffer: &wgpu::Buffer, data: &[u8]) -> bool {
    let fits = buffer != dummy && buffer.size() == buffer_size(data);
    if fits {
        queue.write_buffer(buffer, 0, data);
    }
    fits
}

/// Write the colors `src` into the buffers of a plot, as `refill` does.
pub fn refill_colors(
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    src: &ColorSource,
    rgba_buf: &wgpu::Buffer,
    scalar_buf: &wgpu::Buffer,
) -> bool {
    match src {
        ColorSource::Uniform { .. } => rgba_buf == dummy && scalar_buf == dummy,
        ColorSource::PerVertexRgba { data } => {
            let colors = data.as_f32().unwrap_or_default();
            scalar_buf == dummy && refill(queue, dummy, rgba_buf, bytemuck::cast_slice(&colors))
        }
        _ => false,
    }
}

/// A buffer of at least 16 bytes that starts with `data`, whose length is a multiple of 4 bytes.
///
/// The queue copies the data. A buffer mapped at its creation would not need the queue, but in WebKit
/// each such buffer makes the page wait for the process that does the graphics work.
pub fn create_buffer_with_data(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    label: &str,
    usage: wgpu::BufferUsages,
    data: &[u8],
) -> wgpu::Buffer {
    let buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some(label),
        size: data.len().max(16) as u64,
        usage: usage | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    queue.write_buffer(&buf, 0, data);
    buf
}

pub fn create_dummy_storage(device: &wgpu::Device, queue: &wgpu::Queue, label: &str) -> wgpu::Buffer {
    create_buffer_with_data(device, queue, label, wgpu::BufferUsages::STORAGE, &[0u8; 32])
}

pub fn pad_vec3_to_vec4(raw: &[f32]) -> Vec<f32> {
    let n = raw.len() / 3;
    let mut out = Vec::with_capacity(n * 4);
    for c in raw.chunks_exact(3) {
        out.push(c[0]);
        out.push(c[1]);
        out.push(c[2]);
        out.push(1.0);
    }
    out
}

pub fn pad_stride_to_vec4(raw: &[f32], stride: u8) -> Vec<f32> {
    match stride {
        4 => raw.to_vec(),
        3 => pad_vec3_to_vec4(raw),
        2 => {
            let n = raw.len() / 2;
            let mut out = Vec::with_capacity(n * 4);
            for c in raw.chunks_exact(2) {
                out.push(c[0]);
                out.push(c[1]);
                out.push(0.0);
                out.push(1.0);
            }
            out
        }
        1 => raw.iter().flat_map(|&v| [v, 0.0, 0.0, 1.0]).collect(),
        _ => vec![0.0; 4],
    }
}

pub fn pad_stride_to_vec2(raw: &[f32], stride: u8) -> Vec<f32> {
    match stride {
        2 => raw.to_vec(),
        1 => raw.iter().flat_map(|&v| [v, v]).collect(),
        _ => vec![0.0; 2],
    }
}

/// A picture for the shaders, as `colormap.wgsl` declares it. `texels` holds 4 bytes for each point, row by row.
fn create_picture(device: &wgpu::Device, queue: &wgpu::Queue, label: &str, width: u32, nearest: bool, texels: &[u8]) -> wgpu::Buffer {
    let header = [width.max(1), u32::from(nearest)];
    let start = std::mem::size_of_val(&header) as u64;
    let buffer = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some(label),
        size: start + texels.len().max(4) as u64,
        usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    queue.write_buffer(&buffer, 0, bytemuck::cast_slice(&header));
    queue.write_buffer(&buffer, start, texels);
    buffer
}

/// A picture with one row: the colors of the colormap, from the lowest value to the highest.
fn create_colormap(device: &wgpu::Device, queue: &wgpu::Queue, colormap: Option<&ColormapData>) -> Option<wgpu::Buffer> {
    let colormap = colormap?;
    Some(create_picture(device, queue, "colormap", colormap.rgba.len / 4, colormap.nearest, colormap.rgba.as_u8_slice()))
}

pub fn color_source_buffers(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    src: &ColorSource,
) -> (u32, [f32; 4], wgpu::Buffer, wgpu::Buffer) {
    match src {
        ColorSource::Uniform { rgba } => (
            0,
            *rgba,
            dummy.clone(),
            dummy.clone(),
        ),
        ColorSource::PerVertexRgba { data } => {
            let f32s = data.as_f32().unwrap_or_default();
            let buf = create_buffer_with_data(
                device,
                queue,
                "vertex_rgba",
                wgpu::BufferUsages::STORAGE,
                bytemuck::cast_slice(&f32s),
            );
            (
                1,
                [1.0; 4],
                buf,
                dummy.clone(),
            )
        }
        ColorSource::PerVertexScalar { data } => {
            let f32s = data.as_f32().unwrap_or_default();
            let buf = create_buffer_with_data(
                device,
                queue,
                "vertex_scalar",
                wgpu::BufferUsages::STORAGE,
                bytemuck::cast_slice(&f32s),
            );
            (
                2,
                [1.0; 4],
                dummy.clone(),
                buf,
            )
        }
        ColorSource::Texture2D { .. } => (
            0,
            [1.0; 4],
            dummy.clone(),
            dummy.clone(),
        ),
    }
}

pub enum CachedPlotGpu {
    Lines {
        uniform_buf: wgpu::Buffer,
        pos_buf: wgpu::Buffer,
        col_rgba_buf: wgpu::Buffer,
        col_scalar_buf: wgpu::Buffer,
        width_buf: wgpu::Buffer,
        orig_idx_buf: wgpu::Buffer,
        colormap: Option<wgpu::Buffer>,
        bind_group: Option<wgpu::BindGroup>,
        uploaded_idx_count: usize,
        /// The revision of the plot, and the view, that the points in `pos_buf` were chosen for.
        chosen_for: Option<(u64, Option<LineView>)>,
        /// The samples of the dash pattern, as Makie gives them.
        pattern_buf: wgpu::Buffer,
        /// The distance along the line to each point, in pixels on the screen.
        lengths_buf: wgpu::Buffer,
        /// The revision of the plot and the view that `lengths_buf` was computed for.
        lengths_for: Option<(u64, LengthsView)>,
    },
    Sprites {
        uniform_buf: wgpu::Buffer,
        pos_buf: wgpu::Buffer,
        col_rgba_buf: wgpu::Buffer,
        col_scalar_buf: wgpu::Buffer,
        attrs_buf: wgpu::Buffer,
        colormap: Option<wgpu::Buffer>,
        bind_group: Option<wgpu::BindGroup>,
        instance_count: u32,
        is_text: bool,
        raw_point_count: usize,
    },
    Mesh {
        uniform_buf: wgpu::Buffer,
        vertex_buf: wgpu::Buffer,
        index_buf: wgpu::Buffer,
        index_count: u32,
        picture: Option<wgpu::Buffer>,
        picture_nearest: bool,
        colormap: Option<wgpu::Buffer>,
        bind_group: Option<wgpu::BindGroup>,
        pick_from_uv: bool,
    },
    MeshScatter {
        uniform_buf: wgpu::Buffer,
        vertex_buf: wgpu::Buffer,
        index_buf: wgpu::Buffer,
        index_count: u32,
        inst_pos_buf: wgpu::Buffer,
        inst_scale_buf: wgpu::Buffer,
        inst_rot_buf: wgpu::Buffer,
        col_rgba_buf: wgpu::Buffer,
        col_scalar_buf: wgpu::Buffer,
        colormap: Option<wgpu::Buffer>,
        bind_group: Option<wgpu::BindGroup>,
        instance_count: u32,
        /// The lowest and highest corner of the box around the mesh.
        mesh_box: [[f32; 3]; 2],
    },
    Volume {
        uniform_buf: wgpu::Buffer,
        vol_tex: (wgpu::Texture, wgpu::TextureView),
        colormap: Option<wgpu::Buffer>,
        bind_group: Option<wgpu::BindGroup>,
    },
    Unsupported,
}

impl CachedPlotGpu {
    /// Free the graphics memory of the buffers and textures of the plot at once. A browser frees
    /// them only when its garbage collector collects them, which can take many figures. Call it only
    /// when nothing draws with them anymore: some may be buffers of the renderer, such as its dummy.
    pub fn destroy(&self) {
        match self {
            CachedPlotGpu::Lines { uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, width_buf, orig_idx_buf, colormap, pattern_buf, lengths_buf, .. } => {
                for b in [uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, width_buf, orig_idx_buf, pattern_buf, lengths_buf] {
                    b.destroy();
                }
                if let Some(b) = colormap { b.destroy() }
            }
            CachedPlotGpu::Sprites { uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, attrs_buf, colormap, .. } => {
                for b in [uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, attrs_buf] {
                    b.destroy();
                }
                if let Some(b) = colormap { b.destroy() }
            }
            CachedPlotGpu::Mesh { uniform_buf, vertex_buf, index_buf, picture, colormap, .. } => {
                for b in [uniform_buf, vertex_buf, index_buf] {
                    b.destroy();
                }
                if let Some(b) = picture { b.destroy() }
                if let Some(b) = colormap { b.destroy() }
            }
            CachedPlotGpu::MeshScatter { uniform_buf, vertex_buf, index_buf, inst_pos_buf, inst_scale_buf, inst_rot_buf, col_rgba_buf, col_scalar_buf, colormap, .. } => {
                for b in [uniform_buf, vertex_buf, index_buf, inst_pos_buf, inst_scale_buf, inst_rot_buf, col_rgba_buf, col_scalar_buf] {
                    b.destroy();
                }
                if let Some(b) = colormap { b.destroy() }
            }
            CachedPlotGpu::Volume { uniform_buf, vol_tex, colormap, .. } => {
                uniform_buf.destroy();
                vol_tex.0.destroy();
                if let Some(b) = colormap { b.destroy() }
            }
            CachedPlotGpu::Unsupported => {}
        }
    }
}

pub struct GpuPlotRecord {
    pub revision: u64,
    pub gpu: CachedPlotGpu,
    /// The uniforms that the GPU has.
    pub uniforms: Vec<u8>,
}

pub struct GpuResourceCache {
    pub plots: HashMap<u64, GpuPlotRecord>,
}

impl Default for GpuResourceCache {
    fn default() -> Self {
        Self {
            plots: HashMap::new(),
        }
    }
}

pub fn build_lines_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    data: &LinesData,
) -> CachedPlotGpu {
    let (_, _, col_rgba_buf, col_scalar_buf) =
        color_source_buffers(device, queue, dummy, &data.colors);
    let width_buf = match &data.linewidth {
        ScalarOrBuffer::Buffer { data: wb, .. } => {
            let f = wb.as_f32().unwrap_or_default();
            create_buffer_with_data(
                device,
                queue,
                "lines_width",
                wgpu::BufferUsages::STORAGE,
                bytemuck::cast_slice(&f),
            )
        }
        _ => dummy.clone(),
    };
    let colormap = create_colormap(device, queue, data.colormap.as_ref());
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("lines_uniform"),
        size: std::mem::size_of::<crate::uniforms::LinesUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Lines {
        uniform_buf,
        pos_buf: dummy.clone(),
        col_rgba_buf,
        col_scalar_buf,
        width_buf,
        orig_idx_buf: dummy.clone(),
        colormap,
        bind_group: None,
        uploaded_idx_count: 0,
        chosen_for: None,
        pattern_buf: dummy.clone(),
        lengths_buf: dummy.clone(),
        lengths_for: None,
    }
}

/// What the distances along a line on the screen depend on: the matrix from data to clip space,
/// and the size of the viewport in pixels.
pub type LengthsView = ([f32; 16], [f32; 2]);

/// The distance along the line to each point, in pixels on the screen, for the pattern of a dashed
/// line. A point that is not finite ends a piece of the line, and the next piece starts at 0.
// TODO: this loops over every point after each zoom or pan. Compute it on the GPU for long lines.
pub fn screen_lengths(points: &[f32], to_clip: &glam::Mat4, res_px: [f32; 2]) -> Vec<f32> {
    let mut lengths = Vec::with_capacity(points.len() / 3);
    let mut total = 0.0f32;
    let mut prev: Option<glam::Vec2> = None;
    for p in points.chunks_exact(3) {
        let clip = *to_clip * glam::Vec4::new(p[0], p[1], p[2], 1.0);
        let screen = if clip.is_finite() && clip.w > 1e-5 {
            let ndc = clip.truncate().truncate() / clip.w;
            Some((ndc * 0.5 + 0.5) * glam::Vec2::from(res_px))
        } else {
            None
        };
        match (prev, screen) {
            (Some(a), Some(b)) => total += a.distance(b),
            _ => total = 0.0,
        }
        lengths.push(total);
        prev = screen;
    }
    lengths
}

fn scalar_or_buf_vec4(device: &wgpu::Device, queue: &wgpu::Queue, dummy: &wgpu::Buffer, sob: &ScalarOrBuffer, label: &str) -> wgpu::Buffer {
    match sob {
        ScalarOrBuffer::Buffer { stride, data } => {
            let f = pad_stride_to_vec4(&data.as_f32().unwrap_or_default(), *stride);
            create_buffer_with_data(
                device,
                queue,
                label,
                wgpu::BufferUsages::STORAGE,
                bytemuck::cast_slice(&f),
            )
        }
        _ => dummy.clone(),
    }
}

fn sprite_attrs(
    count: usize,
    quad_scale: &ScalarOrBuffer,
    quad_offset: &ScalarOrBuffer,
    marker_offset: &ScalarOrBuffer,
    rotation: &ScalarOrBuffer,
    sdf_uv: &ScalarOrBuffer,
    strokecolor: &ColorSource,
) -> Vec<SpriteAttrs> {
    // A plot whose points all look the same needs one record, which the shader reads for every point.
    let buffer = |value: &ScalarOrBuffer| matches!(value, ScalarOrBuffer::Buffer { .. });
    let varies = [quad_scale, quad_offset, marker_offset, rotation, sdf_uv].into_iter().any(buffer)
        || matches!(strokecolor, ColorSource::PerVertexRgba { .. });
    let n = if varies { count.max(1) } else { 1 };
    let qs_vec = match quad_scale {
        ScalarOrBuffer::Buffer { stride, data } => {
            pad_stride_to_vec2(&data.as_f32().unwrap_or_default(), *stride)
        }
        _ => Vec::new(),
    };
    let qo_vec = match quad_offset {
        ScalarOrBuffer::Buffer { stride, data } => {
            pad_stride_to_vec2(&data.as_f32().unwrap_or_default(), *stride)
        }
        _ => Vec::new(),
    };
    let mo_vec = match marker_offset {
        ScalarOrBuffer::Buffer { stride, data } => {
            pad_stride_to_vec4(&data.as_f32().unwrap_or_default(), *stride)
        }
        _ => Vec::new(),
    };
    let rot_vec = match rotation {
        ScalarOrBuffer::Buffer { stride, data } => {
            pad_stride_to_vec4(&data.as_f32().unwrap_or_default(), *stride)
        }
        _ => Vec::new(),
    };
    let suv_vec = match sdf_uv {
        ScalarOrBuffer::Buffer { stride, data } => {
            pad_stride_to_vec4(&data.as_f32().unwrap_or_default(), *stride)
        }
        _ => Vec::new(),
    };
    let sc_vec = match strokecolor {
        ColorSource::PerVertexRgba { data } => data.as_f32().unwrap_or_default().into_owned(),
        _ => Vec::new(),
    };
    let mut attrs = Vec::with_capacity(n);
    for i in 0..n {
        let qs = if qs_vec.len() >= (i + 1) * 2 {
            [qs_vec[i * 2], qs_vec[i * 2 + 1]]
        } else {
            [1.0, 1.0]
        };
        let qo = if qo_vec.len() >= (i + 1) * 2 {
            [qo_vec[i * 2], qo_vec[i * 2 + 1]]
        } else {
            [0.0, 0.0]
        };
        let mo = if mo_vec.len() >= (i + 1) * 4 {
            [mo_vec[i * 4], mo_vec[i * 4 + 1], mo_vec[i * 4 + 2], mo_vec[i * 4 + 3]]
        } else {
            [0.0, 0.0, 0.0, 0.0]
        };
        let rot = if rot_vec.len() >= (i + 1) * 4 {
            [rot_vec[i * 4], rot_vec[i * 4 + 1], rot_vec[i * 4 + 2], rot_vec[i * 4 + 3]]
        } else {
            [0.0, 0.0, 0.0, 1.0]
        };
        let suv = if suv_vec.len() >= (i + 1) * 4 {
            [suv_vec[i * 4], suv_vec[i * 4 + 1], suv_vec[i * 4 + 2], suv_vec[i * 4 + 3]]
        } else {
            [0.0, 0.0, 1.0, 1.0]
        };
        let sc = if sc_vec.len() >= (i + 1) * 4 {
            [sc_vec[i * 4], sc_vec[i * 4 + 1], sc_vec[i * 4 + 2], sc_vec[i * 4 + 3]]
        } else {
            [0.0, 0.0, 0.0, 0.0]
        };
        attrs.push(SpriteAttrs {
            quad_scale_offset: [qs[0], qs[1], qo[0], qo[1]],
            marker_offset: mo,
            rotation: rot,
            sdf_uv: suv,
            strokecolor: sc,
        });
    }
    attrs
}

pub fn text_attrs(count: usize, data: &TextData) -> Vec<SpriteAttrs> {
    sprite_attrs(
        count,
        &data.quad_scale,
        &data.quad_offset,
        &data.marker_offset,
        &data.rotation,
        &data.sdf_uv,
        &data.strokecolor,
    )
}

pub fn build_scatter_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    data: &ScatterData,
) -> CachedPlotGpu {
    let positions = data.positions.as_f32().unwrap_or_default();
    let count = positions.len() / 3;
    let pos_buf = create_buffer_with_data(
        device,
        queue,
        "scatter_pos",
        wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&pad_vec3_to_vec4(&positions)),
    );
    let (_, _, col_rgba_buf, col_scalar_buf) =
        color_source_buffers(device, queue, dummy, &data.colors);
    let attrs = sprite_attrs(
        count,
        &data.quad_scale,
        &data.quad_offset,
        &data.marker_offset,
        &data.rotation,
        &data.sdf_uv,
        &data.strokecolor,
    );
    let usage = wgpu::BufferUsages::STORAGE;
    let attrs_buf = create_buffer_with_data(device, queue, "sprite_attrs", usage, bytemuck::cast_slice(&attrs));
    let colormap = create_colormap(device, queue, data.colormap.as_ref());
    // The picture that the markers show takes the place of the colormap.
    let colormap = match &data.colors {
        ColorSource::Texture2D { width, data, .. } => Some(create_picture(device, queue, "picture", *width, false, data.as_u8_slice())),
        _ => colormap,
    };
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("sprites_uniform"),
        size: std::mem::size_of::<crate::uniforms::SpritesUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Sprites {
        uniform_buf,
        pos_buf,
        col_rgba_buf,
        col_scalar_buf,
        attrs_buf,
        colormap,
        bind_group: None,
        instance_count: count as u32,
        is_text: false,
        raw_point_count: count,
    }
}

pub fn build_text_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    data: &TextData,
) -> CachedPlotGpu {
    let positions = data.positions.as_f32().unwrap_or_default();
    let count = positions.len() / 3;
    let pos4 = pad_vec3_to_vec4(&positions);
    let pos_buf = create_buffer_with_data(
        device,
        queue,
        "text_pos",
        wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&pos4),
    );
    let (_, _, col_rgba_buf, col_scalar_buf) =
        color_source_buffers(device, queue, dummy, &data.colors);
    let attrs_buf = create_buffer_with_data(
        device,
        queue,
        "sprite_attrs",
        wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&text_attrs(count, data)),
    );
    let colormap = create_colormap(device, queue, data.colormap.as_ref());
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("text_uniform"),
        size: std::mem::size_of::<crate::uniforms::SpritesUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Sprites {
        uniform_buf,
        pos_buf,
        col_rgba_buf,
        col_scalar_buf,
        attrs_buf,
        colormap,
        bind_group: None,
        instance_count: count as u32,
        is_text: true,
        raw_point_count: count,
    }
}

pub fn mesh_vertices(data: &MeshData) -> Vec<MeshVertex> {
    let pos = data.positions.as_f32().unwrap_or_default();
    let vcount = pos.len() / 3;
    let normals = data
        .normals
        .as_ref()
        .and_then(|n| n.as_f32().ok())
        .unwrap_or_default();
    let uvs = data
        .uvs
        .as_ref()
        .and_then(|u| u.as_f32().ok())
        .unwrap_or_default();
    let vertex_rgba = match &data.colors {
        ColorSource::PerVertexRgba { data: cb } => cb.as_f32().unwrap_or_default().into_owned(),
        _ => Vec::new(),
    };
    let vertex_scalar = match &data.colors {
        ColorSource::PerVertexScalar { data: sb } => sb.as_f32().unwrap_or_default().into_owned(),
        _ => Vec::new(),
    };

    let mut verts = Vec::with_capacity(vcount);
    for i in 0..vcount {
        let p = [pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]];
        let n = if normals.len() >= (i + 1) * 3 {
            [normals[i * 3], normals[i * 3 + 1], normals[i * 3 + 2]]
        } else {
            [0.0, 0.0, 1.0]
        };
        let uv = if uvs.len() >= (i + 1) * 2 {
            [uvs[i * 2], uvs[i * 2 + 1]]
        } else {
            [0.0, 0.0]
        };
        let c = if vertex_rgba.len() >= (i + 1) * 4 {
            [
                vertex_rgba[i * 4],
                vertex_rgba[i * 4 + 1],
                vertex_rgba[i * 4 + 2],
                vertex_rgba[i * 4 + 3],
            ]
        } else {
            [1.0, 1.0, 1.0, 1.0]
        };
        let s = vertex_scalar.get(i).copied().unwrap_or(0.0);
        verts.push(MeshVertex {
            position: p,
            normal: n,
            uv,
            color: c,
            scalar: s,
        });
    }
    verts
}

pub fn build_mesh_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    data: &MeshData,
) -> CachedPlotGpu {
    let verts = mesh_vertices(data);
    let faces = data.faces.as_u32_vec().unwrap_or_default();
    let vertex_buf = create_buffer_with_data(
        device,
        queue,
        "mesh_verts",
        wgpu::BufferUsages::VERTEX,
        bytemuck::cast_slice(&verts),
    );
    let index_buf = create_buffer_with_data(
        device,
        queue,
        "mesh_indices",
        wgpu::BufferUsages::INDEX,
        bytemuck::cast_slice(&faces),
    );

    let (picture, picture_nearest, pick_from_uv) = match &data.colors {
        ColorSource::Texture2D {
            width,
            interpolate,
            data: tex_data,
            ..
        } => {
            (Some(create_picture(device, queue, "picture", *width, false, tex_data.as_u8_slice())), !*interpolate, true)
        }
        _ => (None, false, false),
    };

    let colormap = create_colormap(device, queue, data.colormap.as_ref());
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("mesh_uniform"),
        size: std::mem::size_of::<crate::uniforms::MeshUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Mesh {
        uniform_buf,
        vertex_buf,
        index_buf,
        index_count: faces.len() as u32,
        picture,
        picture_nearest,
        colormap,
        bind_group: None,
        pick_from_uv,
    }
}

pub fn build_meshscatter_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    data: &MeshScatterData,
) -> CachedPlotGpu {
    let pos = data.mesh_positions.as_f32().unwrap_or_default();
    let vcount = pos.len() / 3;
    let normals = data
        .mesh_normals
        .as_ref()
        .and_then(|n| n.as_f32().ok())
        .unwrap_or_default();
    let uvs = data
        .mesh_uvs
        .as_ref()
        .and_then(|u| u.as_f32().ok())
        .unwrap_or_default();
    let mut verts = Vec::with_capacity(vcount);
    for i in 0..vcount {
        let p = [pos[i * 3], pos[i * 3 + 1], pos[i * 3 + 2]];
        let n = if normals.len() >= (i + 1) * 3 {
            [normals[i * 3], normals[i * 3 + 1], normals[i * 3 + 2]]
        } else {
            [0.0, 0.0, 1.0]
        };
        let uv = if uvs.len() >= (i + 1) * 2 {
            [uvs[i * 2], uvs[i * 2 + 1]]
        } else {
            [0.0, 0.0]
        };
        verts.push(MeshScatterVertex {
            position: p,
            normal: n,
            uv,
        });
    }
    let faces = data.mesh_faces.as_u32_vec().unwrap_or_default();
    let vertex_buf = create_buffer_with_data(
        device,
        queue,
        "ms_verts",
        wgpu::BufferUsages::VERTEX,
        bytemuck::cast_slice(&verts),
    );
    let index_buf = create_buffer_with_data(
        device,
        queue,
        "ms_indices",
        wgpu::BufferUsages::INDEX,
        bytemuck::cast_slice(&faces),
    );
    let inst_pos_raw = data.instance_positions.as_f32().unwrap_or_default();
    let instance_count = (inst_pos_raw.len() / 3) as u32;
    let inst_pos4 = pad_vec3_to_vec4(&inst_pos_raw);
    let inst_pos_buf = create_buffer_with_data(
        device,
        queue,
        "ms_inst_pos",
        wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&inst_pos4),
    );
    let inst_scale_buf = scalar_or_buf_vec4(device, queue, dummy, &data.instance_scales, "ms_inst_scale");
    let inst_rot_buf = scalar_or_buf_vec4(device, queue, dummy, &data.instance_rotations, "ms_inst_rot");
    let (_, _, col_rgba_buf, col_scalar_buf) =
        color_source_buffers(device, queue, dummy, &data.colors);
    let colormap = create_colormap(device, queue, data.colormap.as_ref());
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("ms_uniform"),
        size: std::mem::size_of::<crate::uniforms::MeshScatterUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::MeshScatter {
        uniform_buf,
        vertex_buf,
        index_buf,
        index_count: faces.len() as u32,
        inst_pos_buf,
        inst_scale_buf,
        inst_rot_buf,
        col_rgba_buf,
        col_scalar_buf,
        colormap,
        bind_group: None,
        instance_count,
        mesh_box: [f32::min as fn(f32, f32) -> f32, f32::max].map(|pick| {
            let corner = |axis: usize| verts.iter().map(|vertex| vertex.position[axis]).reduce(pick).unwrap_or(0.0);
            [corner(0), corner(1), corner(2)]
        }),
    }
}

pub fn build_plot_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    entry: &PlotEntry,
) -> CachedPlotGpu {
    match &entry.payload.primitive {
        PrimitiveKind::Lines(d) => build_lines_gpu(device, queue, dummy, d),
        PrimitiveKind::Scatter(d) => build_scatter_gpu(device, queue, dummy, d),
        PrimitiveKind::Text(d) => build_text_gpu(device, queue, dummy, d),
        PrimitiveKind::Mesh(d) => build_mesh_gpu(device, queue, d),
        PrimitiveKind::MeshScatter(d) => build_meshscatter_gpu(device, queue, dummy, d),
        PrimitiveKind::Volume(d) => build_volume_gpu(device, queue, d),
        PrimitiveKind::Voxels(d) => build_voxels_gpu(device, queue, d),
    }
}

pub fn build_volume_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    data: &VolumeData,
) -> CachedPlotGpu {
    let nx = data.dims[0].max(1);
    let ny = data.dims[1].max(1);
    let nz = data.dims[2].max(1);
    let expected = (nx as usize) * (ny as usize) * (nz as usize);
    let mut scalars = data.data.as_f32().unwrap_or_default().into_owned();
    scalars.resize(expected, 0.0);

    let tex = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("volume_3d_r32f"),
        size: wgpu::Extent3d {
            width: nx,
            height: ny,
            depth_or_array_layers: nz,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D3,
        format: wgpu::TextureFormat::R32Float,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    queue.write_texture(
        tex.as_image_copy(),
        bytemuck::cast_slice(&scalars),
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(nx * 4),
            rows_per_image: Some(ny),
        },
        wgpu::Extent3d {
            width: nx,
            height: ny,
            depth_or_array_layers: nz,
        },
    );
    let vol_view = tex.create_view(&wgpu::TextureViewDescriptor {
        dimension: Some(wgpu::TextureViewDimension::D3),
        ..Default::default()
    });
    let colormap = create_colormap(device, queue, Some(&data.colormap));
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("volume_uniform"),
        size: std::mem::size_of::<crate::uniforms::VolumeUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Volume {
        uniform_buf,
        vol_tex: (tex, vol_view),
        colormap,
        bind_group: None,
    }
}

pub fn build_voxels_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    data: &VoxelsData,
) -> CachedPlotGpu {
    let nx = data.dims[0] as usize;
    let ny = data.dims[1] as usize;
    let nz = data.dims[2] as usize;
    let raw = data.data.as_u8_slice();

    let cell_color = |id: u8| -> [f32; 4] {
        if let Some(c) = data.palette_rgba.get(id as usize) {
            return *c;
        }
        if id == 0 {
            return [0.0, 0.0, 0.0, 0.0];
        }
        if let Some(cm) = &data.colormap {
            let rgba_bytes = cm.rgba.as_u8_slice();
            let n_c = (rgba_bytes.len() / 4).max(1);
            let span = (cm.range[1] - cm.range[0]).max(1e-6);
            let t = ((id as f32 - cm.range[0]) / span).clamp(0.0, 1.0);
            let ci = ((t * (n_c - 1) as f32).round() as usize).min(n_c - 1);
            return [
                rgba_bytes[ci * 4] as f32 / 255.0,
                rgba_bytes[ci * 4 + 1] as f32 / 255.0,
                rgba_bytes[ci * 4 + 2] as f32 / 255.0,
                rgba_bytes[ci * 4 + 3] as f32 / 255.0,
            ];
        }
        let t = id as f32 / 255.0;
        [0.2 + 0.7 * t, 0.4 + 0.4 * (1.0 - t), 0.7, 1.0]
    };

    let cell_at = |i: isize, j: isize, k: isize| -> [f32; 4] {
        if i < 0 || j < 0 || k < 0 || i >= nx as isize || j >= ny as isize || k >= nz as isize {
            return [0.0, 0.0, 0.0, 0.0];
        }
        let idx = (i as usize) + nx * ((j as usize) + ny * (k as usize));
        let id = raw.get(idx).copied().unwrap_or(0);
        cell_color(id)
    };

    let mut verts: Vec<MeshVertex> = Vec::new();
    let mut indices: Vec<u32> = Vec::new();

    if nx > 0 && ny > 0 && nz > 0 {
        let dx = (data.bounds_max[0] - data.bounds_min[0]) / nx as f32;
        let dy = (data.bounds_max[1] - data.bounds_min[1]) / ny as f32;
        let dz = (data.bounds_max[2] - data.bounds_min[2]) / nz as f32;
        let gap = data.gap.clamp(0.0, 0.9);
        let pad_x = 0.5 * gap * dx;
        let pad_y = 0.5 * gap * dy;
        let pad_z = 0.5 * gap * dz;
        let has_gap = gap > 1e-4;

        // 6 outward faces of a unit voxel box (CCW looking from outside).
        const FACES: [([isize; 3], [f32; 3], [[f32; 3]; 4]); 6] = [
            ([-1, 0, 0], [-1.0, 0.0, 0.0], [[0., 0., 0.], [0., 0., 1.], [0., 1., 1.], [0., 1., 0.]]),
            ([1, 0, 0], [1.0, 0.0, 0.0], [[1., 0., 0.], [1., 1., 0.], [1., 1., 1.], [1., 0., 1.]]),
            ([0, -1, 0], [0.0, -1.0, 0.0], [[0., 0., 0.], [1., 0., 0.], [1., 0., 1.], [0., 0., 1.]]),
            ([0, 1, 0], [0.0, 1.0, 0.0], [[0., 1., 0.], [0., 1., 1.], [1., 1., 1.], [1., 1., 0.]]),
            ([0, 0, -1], [0.0, 0.0, -1.0], [[0., 0., 0.], [0., 1., 0.], [1., 1., 0.], [1., 0., 0.]]),
            ([0, 0, 1], [0.0, 0.0, 1.0], [[0., 0., 1.], [1., 0., 1.], [1., 1., 1.], [0., 1., 1.]]),
        ];

        for k in 0..nz {
            for j in 0..ny {
                for i in 0..nx {
                    let col = cell_at(i as isize, j as isize, k as isize);
                    if col[3] <= 0.001 {
                        continue;
                    }
                    let opaque = col[3] >= 0.999;
                    let x0 = data.bounds_min[0] + i as f32 * dx + pad_x;
                    let x1 = data.bounds_min[0] + (i + 1) as f32 * dx - pad_x;
                    let y0 = data.bounds_min[1] + j as f32 * dy + pad_y;
                    let y1 = data.bounds_min[1] + (j + 1) as f32 * dy - pad_y;
                    let z0 = data.bounds_min[2] + k as f32 * dz + pad_z;
                    let z1 = data.bounds_min[2] + (k + 1) as f32 * dz - pad_z;

                    for (dir, normal, corners) in &FACES {
                        let ncol = cell_at(
                            i as isize + dir[0],
                            j as isize + dir[1],
                            k as isize + dir[2],
                        );
                        let visible_face = has_gap
                            || ncol[3] <= 0.001
                            || (opaque && ncol[3] < 0.999);
                        if !visible_face {
                            continue;
                        }
                        let base = verts.len() as u32;
                        for c in corners {
                            verts.push(MeshVertex {
                                position: [
                                    if c[0] < 0.5 { x0 } else { x1 },
                                    if c[1] < 0.5 { y0 } else { y1 },
                                    if c[2] < 0.5 { z0 } else { z1 },
                                ],
                                normal: *normal,
                                uv: [0.5, 0.5],
                                color: col,
                                scalar: 0.0,
                            });
                        }
                        indices.extend_from_slice(&[base, base + 1, base + 2, base, base + 2, base + 3]);
                    }
                }
            }
        }
    }

    let vertex_buf = create_buffer_with_data(
        device,
        queue,
        "voxels_verts",
        wgpu::BufferUsages::VERTEX,
        bytemuck::cast_slice(&verts),
    );
    let index_buf = create_buffer_with_data(
        device,
        queue,
        "voxels_indices",
        wgpu::BufferUsages::INDEX,
        bytemuck::cast_slice(&indices),
    );
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("voxels_uniform"),
        size: std::mem::size_of::<crate::uniforms::MeshUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Mesh {
        uniform_buf,
        vertex_buf,
        index_buf,
        index_count: indices.len() as u32,
        picture: None,
        picture_nearest: true,
        colormap: None,
        bind_group: None,
        pick_from_uv: false,
    }
}

pub fn decode_atlas_patch_f16_bytes(data: &TypedBuffer) -> Vec<u8> {
    match data.dtype {
        BufferDType::F16 => data.bytes.to_vec(),
        BufferDType::F32 => {
            let mut out = Vec::with_capacity((data.len as usize) * 2);
            for c in data.bytes.chunks_exact(4) {
                let f = f32::from_le_bytes([c[0], c[1], c[2], c[3]]);
                out.extend_from_slice(&f32_to_f16(f).to_le_bytes());
            }
            out
        }
        _ => Vec::new(),
    }
}

fn f32_to_f16(val: f32) -> u16 {
    let bits = val.to_bits();
    let sign = ((bits >> 16) & 0x8000) as u16;
    let exp = ((bits >> 23) & 0xFF) as i32;
    let mant = bits & 0x007F_FFFF;
    if exp == 255 {
        return sign | 0x7C00 | if mant != 0 { 0x0200 } else { 0 };
    }
    let new_exp = exp - 127 + 15;
    if new_exp >= 31 {
        return sign | 0x7C00;
    }
    if new_exp <= 0 {
        if new_exp < -10 {
            return sign;
        }
        let m = (mant | 0x0080_0000) >> (14 - new_exp);
        return sign | (m as u16);
    }
    sign | ((new_exp as u16) << 10) | ((mant >> 13) as u16)
}

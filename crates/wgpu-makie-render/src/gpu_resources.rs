//! GPU buffer/texture helpers and cached per-plot GPU upload state.

use crate::uniforms::{MeshScatterVertex, MeshVertex, SpriteAttrs};
use crate::cull::{MeshPieces, FEWEST_TRIANGLES, PIECE_TRIANGLES};
use bytemuck::{Pod, Zeroable};
use std::collections::HashMap;
use wgpu_makie_proto::{
    BufferDType, ColorSource, ColormapData, LinesData, MeshData, MeshScatterData, PrimitiveKind,
    ScalarOrBuffer, ScatterData, TextData, TextureFormatKind, TypedBuffer, VolumeData, VoxelsData,
};
use wgpu_makie_scene::{LineView, PlotEntry};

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

pub fn create_dummy_rgba_texture(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
) -> (wgpu::Texture, wgpu::TextureView) {
    let tex = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("dummy_rgba"),
        size: wgpu::Extent3d {
            width: 1,
            height: 1,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    queue.write_texture(
        tex.as_image_copy(),
        &[255u8, 255, 255, 255],
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(4),
            rows_per_image: Some(1),
        },
        wgpu::Extent3d {
            width: 1,
            height: 1,
            depth_or_array_layers: 1,
        },
    );
    let view = tex.create_view(&Default::default());
    (tex, view)
}

pub fn create_atlas_texture(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    size: u32,
) -> (wgpu::Texture, wgpu::TextureView) {
    let dim = size.max(16);
    let tex = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("glyph_sdf_atlas"),
        size: wgpu::Extent3d {
            width: dim,
            height: dim,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::R16Float,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    // Initialize with positive distance (outside glyph, f16(16.0) = 0x4C00)
    let init = vec![0x4C00u16; (dim * dim) as usize];
    queue.write_texture(
        tex.as_image_copy(),
        bytemuck::cast_slice(&init),
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(dim * 2),
            rows_per_image: Some(dim),
        },
        wgpu::Extent3d {
            width: dim,
            height: dim,
            depth_or_array_layers: 1,
        },
    );
    let view = tex.create_view(&Default::default());
    (tex, view)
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

/// A picture that gives a mesh or the markers of a scatter plot their colours.
fn upload_picture(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    width: u32,
    height: u32,
    format: TextureFormatKind,
    tex_data: &TypedBuffer,
) -> (wgpu::Texture, wgpu::TextureView) {
    let w = width.max(1);
    let h = height.max(1);
    let wgpu_fmt = match format {
        TextureFormatKind::Rgba8 => wgpu::TextureFormat::Rgba8Unorm,
        TextureFormatKind::R32f => wgpu::TextureFormat::R32Float,
    };
    let bpp = match format {
        TextureFormatKind::Rgba8 => 4,
        TextureFormatKind::R32f => 4,
    };
    let tex = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("picture"),
        size: wgpu::Extent3d {
            width: w,
            height: h,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu_fmt,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    queue.write_texture(
        tex.as_image_copy(),
        tex_data.as_u8_slice(),
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(w * bpp),
            rows_per_image: Some(h),
        },
        wgpu::Extent3d {
            width: w,
            height: h,
            depth_or_array_layers: 1,
        },
    );
    let view = tex.create_view(&Default::default());
    (tex, view)
}

pub fn upload_colormap(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    cmap: Option<&ColormapData>,
    fallback_view: &wgpu::TextureView,
    linear_sampler: &wgpu::Sampler,
    nearest_sampler: &wgpu::Sampler,
) -> (Option<(wgpu::Texture, wgpu::TextureView)>, bool, [f32; 2], [f32; 4], [f32; 4], [f32; 4]) {
    let Some(cm) = cmap else {
        let _ = (linear_sampler, nearest_sampler, fallback_view);
        return (None, false, [0.0, 1.0], [0.0; 4], [0.0; 4], [0.0; 4]);
    };
    let n_colors = (cm.rgba.len as usize / 4).max(1) as u32;
    let tex = device.create_texture(&wgpu::TextureDescriptor {
        label: Some("colormap"),
        size: wgpu::Extent3d {
            width: n_colors,
            height: 1,
            depth_or_array_layers: 1,
        },
        mip_level_count: 1,
        sample_count: 1,
        dimension: wgpu::TextureDimension::D2,
        format: wgpu::TextureFormat::Rgba8Unorm,
        usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::COPY_DST,
        view_formats: &[],
    });
    queue.write_texture(
        tex.as_image_copy(),
        cm.rgba.as_u8_slice(),
        wgpu::TexelCopyBufferLayout {
            offset: 0,
            bytes_per_row: Some(n_colors * 4),
            rows_per_image: Some(1),
        },
        wgpu::Extent3d {
            width: n_colors,
            height: 1,
            depth_or_array_layers: 1,
        },
    );
    let view = tex.create_view(&Default::default());
    (
        Some((tex, view)),
        cm.nearest,
        cm.range,
        cm.lowclip,
        cm.highclip,
        cm.nan_color,
    )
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
            create_dummy_storage(device, queue, "dummy_col_rgba"),
            create_dummy_storage(device, queue, "dummy_col_scalar"),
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
            let _ = dummy;
            (
                1,
                [1.0; 4],
                buf,
                create_dummy_storage(device, queue, "dummy_col_scalar"),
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
                create_dummy_storage(device, queue, "dummy_col_rgba"),
                buf,
            )
        }
        ColorSource::Texture2D { .. } => (
            0,
            [1.0; 4],
            create_dummy_storage(device, queue, "dummy_col_rgba"),
            create_dummy_storage(device, queue, "dummy_col_scalar"),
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
        cmap_tex: Option<(wgpu::Texture, wgpu::TextureView)>,
        cmap_nearest: bool,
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
        cmap_tex: Option<(wgpu::Texture, wgpu::TextureView)>,
        cmap_nearest: bool,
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
        color_tex: Option<(wgpu::Texture, wgpu::TextureView)>,
        color_tex_nearest: bool,
        cmap_tex: Option<(wgpu::Texture, wgpu::TextureView)>,
        cmap_nearest: bool,
        bind_group: Option<wgpu::BindGroup>,
        pick_from_uv: bool,
        /// The pieces for `cull.rs`, if there are enough triangles, and the same as in `mesh_piece.wgsl`.
        pieces: MeshPieces,
        pieces_buf: wgpu::Buffer,
        /// How many layers the triangles have, if their order allows layers: see `mesh_layers`.
        layers: Option<u32>,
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
        cmap_tex: Option<(wgpu::Texture, wgpu::TextureView)>,
        cmap_nearest: bool,
        bind_group: Option<wgpu::BindGroup>,
        instance_count: u32,
        /// The lowest and highest corner of the box around the mesh.
        mesh_box: [[f32; 3]; 2],
    },
    Volume {
        uniform_buf: wgpu::Buffer,
        vol_tex: (wgpu::Texture, wgpu::TextureView),
        cmap_tex: Option<(wgpu::Texture, wgpu::TextureView)>,
        cmap_nearest: bool,
        bind_group: Option<wgpu::BindGroup>,
    },
    Unsupported,
}

impl CachedPlotGpu {
    /// Free the graphics memory of the buffers and textures of the plot at once. A browser frees
    /// them only when its garbage collector collects them, which can take many figures. Call it only
    /// when nothing draws with them anymore: some may be buffers of the renderer, such as its dummy.
    pub fn destroy(&self) {
        let destroy_texture = |t: &Option<(wgpu::Texture, wgpu::TextureView)>| {
            if let Some((t, _)) = t {
                t.destroy();
            }
        };
        match self {
            CachedPlotGpu::Lines { uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, width_buf, orig_idx_buf, cmap_tex, pattern_buf, lengths_buf, .. } => {
                for b in [uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, width_buf, orig_idx_buf, pattern_buf, lengths_buf] {
                    b.destroy();
                }
                destroy_texture(cmap_tex);
            }
            CachedPlotGpu::Sprites { uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, attrs_buf, cmap_tex, .. } => {
                for b in [uniform_buf, pos_buf, col_rgba_buf, col_scalar_buf, attrs_buf] {
                    b.destroy();
                }
                destroy_texture(cmap_tex);
            }
            CachedPlotGpu::Mesh { uniform_buf, vertex_buf, index_buf, pieces_buf, color_tex, cmap_tex, .. } => {
                for b in [uniform_buf, vertex_buf, index_buf, pieces_buf] {
                    b.destroy();
                }
                destroy_texture(color_tex);
                destroy_texture(cmap_tex);
            }
            CachedPlotGpu::MeshScatter { uniform_buf, vertex_buf, index_buf, inst_pos_buf, inst_scale_buf, inst_rot_buf, col_rgba_buf, col_scalar_buf, cmap_tex, .. } => {
                for b in [uniform_buf, vertex_buf, index_buf, inst_pos_buf, inst_scale_buf, inst_rot_buf, col_rgba_buf, col_scalar_buf] {
                    b.destroy();
                }
                destroy_texture(cmap_tex);
            }
            CachedPlotGpu::Volume { uniform_buf, vol_tex, cmap_tex, .. } => {
                uniform_buf.destroy();
                vol_tex.0.destroy();
                destroy_texture(cmap_tex);
            }
            CachedPlotGpu::Unsupported => {}
        }
    }
}

pub struct GpuPlotRecord {
    pub revision: u64,
    pub gpu: CachedPlotGpu,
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

/// The layer of each vertex of a mesh, as in `layers.rs`, and the number of layers. Triangles that share
/// vertices, such as those of one polygon, get the same layer. The result is `None` if later triangles use
/// vertices of an earlier layer, so that no such numbers follow the order of drawing.
fn mesh_layers(faces: &[u32], vertices: usize) -> Option<(Vec<u32>, u32)> {
    let mut layers = vec![0; vertices];
    let (mut count, mut first, mut last) = (0, 0, 0);
    for triangle in faces.chunks_exact(3) {
        let (low, high) = (*triangle.iter().min()?, *triangle.iter().max()?);
        if count == 0 || low > last {
            (count, first, last) = (count + 1, low, high);
        } else if low < first {
            return None;
        }
        last = last.max(high);
        for &vertex in triangle {
            *layers.get_mut(vertex as usize)? = count - 1;
        }
    }
    Some((layers, count))
}

/// The box around some triangles, with the largest layer among them, and where their corners begin: `MeshPiece`
/// in `mesh_piece.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct PieceBox {
    low: [f32; 3],
    first: u32,
    high: [f32; 3],
    layer: u32,
}

impl PieceBox {
    fn around(verts: &[MeshVertex], triangle: &[u32], first: u32) -> Self {
        let mut piece = Self { low: [f32::INFINITY; 3], first, high: [f32::NEG_INFINITY; 3], layer: 0 };
        for vertex in triangle.iter().filter_map(|&corner| verts.get(corner as usize)) {
            // `mesh.wgsl` draws a missing height at 0.
            let [x, y, z] = vertex.position;
            let at = [x, y, if z.is_nan() { 0.0 } else { z }];
            piece = piece.with(&Self { low: at, first, high: at, layer: vertex.layer });
        }
        piece
    }

    fn with(&self, other: &Self) -> Self {
        Self {
            low: std::array::from_fn(|axis| self.low[axis].min(other.low[axis])),
            first: self.first,
            high: std::array::from_fn(|axis| self.high[axis].max(other.high[axis])),
            layer: self.layer.max(other.layer),
        }
    }

    /// The sum of the sides of the box.
    fn size(&self) -> f32 {
        (0..3).map(|axis| self.high[axis] - self.low[axis]).sum()
    }
}

/// Cut a mesh into pieces for `cull.rs`, if it has enough triangles. A small box around a piece is hidden more
/// often, so a triangle joins the piece before it only if the box stays at most twice as large as the larger of
/// the two. That keeps neighbours in a surface together, and separates polygons that lie far from each other.
fn mesh_pieces(verts: &[MeshVertex], corners: &[u32]) -> (MeshPieces, Vec<PieceBox>) {
    if corners.len() < 3 * FEWEST_TRIANGLES as usize {
        return (MeshPieces::default(), vec![PieceBox::zeroed()]);
    }
    let mut pieces: Vec<PieceBox> = Vec::new();
    for (k, triangle) in corners.chunks(3).enumerate() {
        let first = 3 * k as u32;
        let next = PieceBox::around(verts, triangle, first);
        if let Some(piece) = pieces.last_mut().filter(|piece| first - piece.first < 3 * PIECE_TRIANGLES) {
            let both = piece.with(&next);
            if both.size() <= 2.0 * piece.size().max(next.size()) {
                *piece = both;
                continue;
            }
        }
        pieces.push(next);
    }
    pieces.push(PieceBox { first: corners.len() as u32, ..PieceBox::zeroed() });
    let firsts = pieces.iter().map(|piece| piece.first).collect();
    (MeshPieces { corners: corners.into(), firsts }, pieces)
}

pub fn build_lines_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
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
        _ => create_dummy_storage(device, queue, "dummy_lw"),
    };
    let (cmap_tex, cmap_nearest, _, _, _, _) = upload_colormap(
        device,
        queue,
        data.colormap.as_ref(),
        fallback_tex,
        linear_samp,
        nearest_samp,
    );
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("lines_uniform"),
        size: std::mem::size_of::<crate::uniforms::LinesUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Lines {
        uniform_buf,
        pos_buf: create_dummy_storage(device, queue, "lines_pos"),
        col_rgba_buf,
        col_scalar_buf,
        width_buf,
        orig_idx_buf: create_dummy_storage(device, queue, "lines_orig_idx"),
        cmap_tex,
        cmap_nearest,
        bind_group: None,
        uploaded_idx_count: 0,
        chosen_for: None,
        pattern_buf: create_dummy_storage(device, queue, "lines_pattern"),
        lengths_buf: create_dummy_storage(device, queue, "lines_lengths"),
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

fn scalar_or_buf_vec4(device: &wgpu::Device, queue: &wgpu::Queue, sob: &ScalarOrBuffer, label: &str) -> wgpu::Buffer {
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
        _ => create_dummy_storage(device, queue, label),
    }
}

fn pack_sprite_attrs(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    count: usize,
    quad_scale: &ScalarOrBuffer,
    quad_offset: &ScalarOrBuffer,
    marker_offset: &ScalarOrBuffer,
    rotation: &ScalarOrBuffer,
    sdf_uv: &ScalarOrBuffer,
    strokecolor: &ColorSource,
) -> wgpu::Buffer {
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
    create_buffer_with_data(
        device,
        queue,
        "sprite_attrs",
        wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&attrs),
    )
}

pub fn build_scatter_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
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
    let attrs_buf = pack_sprite_attrs(
        device,
        queue,
        count,
        &data.quad_scale,
        &data.quad_offset,
        &data.marker_offset,
        &data.rotation,
        &data.sdf_uv,
        &data.strokecolor,
    );
    let (cmap_tex, cmap_nearest, _, _, _, _) = upload_colormap(
        device,
        queue,
        data.colormap.as_ref(),
        fallback_tex,
        linear_samp,
        nearest_samp,
    );
    // The picture that the markers show takes the place of the colormap.
    let cmap_tex = match &data.colors {
        ColorSource::Texture2D { width, height, format, data, .. } => Some(upload_picture(device, queue, *width, *height, *format, data)),
        _ => cmap_tex,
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
        cmap_tex,
        cmap_nearest,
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
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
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
    let attrs_buf = pack_sprite_attrs(
        device,
        queue,
        count,
        &data.quad_scale,
        &data.quad_offset,
        &data.marker_offset,
        &data.rotation,
        &data.sdf_uv,
        &data.strokecolor,
    );
    let (cmap_tex, cmap_nearest, _, _, _, _) = upload_colormap(
        device,
        queue,
        data.colormap.as_ref(),
        fallback_tex,
        linear_samp,
        nearest_samp,
    );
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
        cmap_tex,
        cmap_nearest,
        bind_group: None,
        instance_count: count as u32,
        is_text: true,
        raw_point_count: count,
    }
}

pub fn build_mesh_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
    data: &MeshData,
) -> CachedPlotGpu {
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

    let faces = data.faces.as_u32_vec().unwrap_or_default();
    let (layer_of, layers) = mesh_layers(&faces, vcount).unzip();
    let layer_of: Vec<u32> = layer_of.unwrap_or_default();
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
            layer: layer_of.get(i).copied().unwrap_or(0),
        });
    }

    let (pieces, boxes) = mesh_pieces(&verts, &faces);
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
        wgpu::BufferUsages::INDEX | wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&faces),
    );

    let (color_tex, color_tex_nearest, pick_from_uv) = match &data.colors {
        ColorSource::Texture2D {
            width,
            height,
            format,
            interpolate,
            data: tex_data,
        } => {
            (Some(upload_picture(device, queue, *width, *height, *format, tex_data)), !*interpolate, true)
        }
        _ => (None, false, false),
    };

    let (cmap_tex, cmap_nearest, _, _, _, _) = upload_colormap(
        device,
        queue,
        data.colormap.as_ref(),
        fallback_tex,
        linear_samp,
        nearest_samp,
    );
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
        color_tex,
        color_tex_nearest,
        cmap_tex,
        cmap_nearest,
        bind_group: None,
        pick_from_uv,
        pieces_buf: create_buffer_with_data(device, queue, "mesh_pieces", wgpu::BufferUsages::STORAGE, bytemuck::cast_slice(&boxes)),
        pieces,
        layers,
    }
}

pub fn build_meshscatter_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    dummy: &wgpu::Buffer,
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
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
    let inst_scale_buf = scalar_or_buf_vec4(device, queue, &data.instance_scales, "ms_inst_scale");
    let inst_rot_buf = scalar_or_buf_vec4(device, queue, &data.instance_rotations, "ms_inst_rot");
    let (_, _, col_rgba_buf, col_scalar_buf) =
        color_source_buffers(device, queue, dummy, &data.colors);
    let (cmap_tex, cmap_nearest, _, _, _, _) = upload_colormap(
        device,
        queue,
        data.colormap.as_ref(),
        fallback_tex,
        linear_samp,
        nearest_samp,
    );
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
        cmap_tex,
        cmap_nearest,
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
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
    entry: &PlotEntry,
) -> CachedPlotGpu {
    match &entry.payload.primitive {
        PrimitiveKind::Lines(d) => build_lines_gpu(
            device,
            queue,
            dummy,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
        PrimitiveKind::Scatter(d) => build_scatter_gpu(
            device,
            queue,
            dummy,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
        PrimitiveKind::Text(d) => build_text_gpu(
            device,
            queue,
            dummy,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
        PrimitiveKind::Mesh(d) => build_mesh_gpu(
            device,
            queue,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
        PrimitiveKind::MeshScatter(d) => build_meshscatter_gpu(
            device,
            queue,
            dummy,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
        PrimitiveKind::Volume(d) => build_volume_gpu(
            device,
            queue,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
        PrimitiveKind::Voxels(d) => build_voxels_gpu(
            device,
            queue,
            fallback_tex,
            linear_samp,
            nearest_samp,
            d,
        ),
    }
}

pub fn build_volume_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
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
    let (cmap_tex, cmap_nearest, _, _, _, _) = upload_colormap(
        device,
        queue,
        Some(&data.colormap),
        fallback_tex,
        linear_samp,
        nearest_samp,
    );
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("volume_uniform"),
        size: std::mem::size_of::<crate::uniforms::VolumeUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    CachedPlotGpu::Volume {
        uniform_buf,
        vol_tex: (tex, vol_view),
        cmap_tex,
        cmap_nearest,
        bind_group: None,
    }
}

pub fn build_voxels_gpu(
    device: &wgpu::Device,
    queue: &wgpu::Queue,
    fallback_tex: &wgpu::TextureView,
    linear_samp: &wgpu::Sampler,
    nearest_samp: &wgpu::Sampler,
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
                                layer: 0,
                            });
                        }
                        indices.extend_from_slice(&[base, base + 1, base + 2, base, base + 2, base + 3]);
                    }
                }
            }
        }
    }

    let (pieces, boxes) = mesh_pieces(&verts, &indices);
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
        wgpu::BufferUsages::INDEX | wgpu::BufferUsages::STORAGE,
        bytemuck::cast_slice(&indices),
    );
    let uniform_buf = device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("voxels_uniform"),
        size: std::mem::size_of::<crate::uniforms::MeshUniforms>() as u64,
        usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    });
    let _ = (fallback_tex, linear_samp, nearest_samp);
    CachedPlotGpu::Mesh {
        uniform_buf,
        vertex_buf,
        index_buf,
        index_count: indices.len() as u32,
        color_tex: None,
        color_tex_nearest: true,
        cmap_tex: None,
        cmap_nearest: false,
        bind_group: None,
        pick_from_uv: false,
        pieces_buf: create_buffer_with_data(device, queue, "mesh_pieces", wgpu::BufferUsages::STORAGE, bytemuck::cast_slice(&boxes)),
        pieces,
        layers: None,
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

//! Leave out what is hidden. A plot of many pieces, such as markers, line segments, the meshes of a mesh
//! scatter plot or the triangles of a mesh, often hides most of them behind the others. So each frame
//! draws such plots in two parts:
//!
//! ```text
//! ┌─────────────────────┐   ┌─────────────────────┐   ┌──────────────────────┐
//! │ draw the pieces     │   │ test every piece:   │   │ draw the pieces that │
//! │ that were visible   │──▶│ does the depth so   │──▶│ are visible but      │
//! │ in the last frame   │   │ far hide it whole?  │   │ missing              │
//! └─────────────────────┘   └──────────┬──────────┘   └──────────────────────┘
//!            ▲                         │ the visible pieces,
//!            └─────────────────────────┘ for the next frame
//! ```
//!
//! A piece is left out only if everything in the rectangle around it is nearer than its nearest point, so
//! the picture is the same as with all pieces. That holds for every size, shape and rotation. Plots that mix with
//! what is behind them hide nothing in the test, and are drawn once, after the opaque ones.
//!
//! This way, a missing piece is drawn after pieces that should come later. That is wrong where two of them have the
//! same depth, because there the later one has to be on top. So if the camera looks straight along an axis
//! of a plot, as in a 2D axis, the first part draws only the depth, and the second draws all visible pieces in
//! their order. That takes up to 70 % longer.
//!
//! The plots of a 2D axis usually all have the same depth. There, `layers.rs` turns the order of drawing into
//! depths if it can, so that a marker hides the ones drawn before it and the faster way works.
//!
//! A piece of a mesh is up to 64 triangles that follow each other in its list of faces, because a test of each
//! triangle would take longer than drawing it. A triangle that lies far from the ones before it starts a new
//! piece, so a small polygon is a piece of its own. Polygons and surfaces are meshes too.

use crate::gpu_resources::create_buffer_with_data;
use bytemuck::{Pod, Zeroable};
use std::sync::{Arc, OnceLock};
use wgpu_makie_proto::PrimitiveKind;

/// A plot with fewer pieces is drawn whole, because the test would take longer than drawing them.
pub const FEWEST_PIECES: u32 = 50_000;
/// The largest number of triangles in a piece of a mesh.
pub const PIECE_TRIANGLES: u32 = 64;
/// A mesh with fewer triangles is drawn whole.
pub const FEWEST_TRIANGLES: u32 = 128_000;
/// The number of pieces that a workgroup of `cull.wgsl` tests.
const GROUP: u32 = 1024;
/// The bytes of the arguments of one draw call.
const DRAW: u64 = 20;

/// `Cull` in `cull.wgsl`.
#[repr(C)]
#[derive(Clone, Copy, Pod, Zeroable)]
struct CullUniforms {
    origin: [f32; 2],
    size: [f32; 2],
    mesh_low: [f32; 3],
    count: u32,
    mesh_high: [f32; 3],
    levels: u32,
    transparent: u32,
    _pad: [u32; 3],
}

#[derive(Clone, Copy, PartialEq, Eq)]
pub enum PieceKind {
    Sprites,
    Lines,
    MeshScatter,
    Mesh,
}

/// How many pieces a plot has, or triangles if it is a mesh. A volume has none, and `None` also stands for voxels, whose triangles are
/// known only once they are made.
pub fn pieces_of(primitive: &PrimitiveKind) -> Option<(PieceKind, u32)> {
    Some(match primitive {
        PrimitiveKind::Scatter(d) => (PieceKind::Sprites, d.positions.len / 3),
        PrimitiveKind::Text(d) => (PieceKind::Sprites, d.positions.len / 3),
        PrimitiveKind::Lines(d) => (PieceKind::Lines, d.positions.len / 3),
        PrimitiveKind::MeshScatter(d) => (PieceKind::MeshScatter, d.instance_positions.len / 3),
        PrimitiveKind::Mesh(d) => (PieceKind::Mesh, d.faces.len / 3),
        PrimitiveKind::Voxels(_) | PrimitiveKind::Volume(_) => return None,
    })
}

impl PieceKind {
    /// A plot for which `pieces_of` gives a smaller number is drawn whole.
    pub fn fewest(self) -> u32 {
        match self {
            PieceKind::Sprites | PieceKind::Lines | PieceKind::MeshScatter => FEWEST_PIECES,
            PieceKind::Mesh => FEWEST_TRIANGLES,
        }
    }
}

/// The pieces of a plot, and the viewport `[x, y, width, height]` that they appear in, in pixels.
pub struct Pieces<'a> {
    pub kind: PieceKind,
    pub count: u32,
    /// How many vertices or indices the graphics card draws for each piece.
    pub vertices: u32,
    pub mesh: Option<&'a MeshPieces>,
    pub transparent: bool,
    /// The lowest and highest corner of the box around the mesh of a mesh scatter plot.
    pub mesh_box: [[f32; 3]; 2],
    pub viewport: [f32; 4],
}

/// The triangles of a mesh, cut into pieces.
#[derive(Clone, PartialEq, Default)]
pub struct MeshPieces {
    /// The corners of all triangles.
    pub corners: Arc<[u32]>,
    /// Where the corners of each piece begin, and then their number.
    pub firsts: Arc<[u32]>,
}

/// A compute pipeline that is made at its first use, because compiling one can take a second.
struct Lazy {
    entry_point: &'static str,
    code: Vec<&'static str>,
    layouts: Vec<wgpu::BindGroupLayout>,
    made: OnceLock<wgpu::ComputePipeline>,
}

impl Lazy {
    fn new(entry_point: &'static str, code: &[&'static str], layouts: &[&wgpu::BindGroupLayout]) -> Self {
        Self { entry_point, code: code.to_vec(), layouts: layouts.iter().map(|&layout| layout.clone()).collect(), made: OnceLock::new() }
    }

    fn get(&self, device: &wgpu::Device) -> &wgpu::ComputePipeline {
        self.made.get_or_init(|| {
            let label = Some(self.entry_point);
            let module = device.create_shader_module(wgpu::ShaderModuleDescriptor { label, source: wgpu::ShaderSource::Wgsl(self.code.concat().into()) });
            let layouts: Vec<_> = self.layouts.iter().map(Some).collect();
            let layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label, bind_group_layouts: &layouts, immediate_size: 0 });
            device.create_compute_pipeline(&wgpu::ComputePipelineDescriptor {
                label,
                layout: Some(&layout),
                module: &module,
                entry_point: label,
                compilation_options: Default::default(),
                cache: None,
            })
        })
    }
}

/// The code of the shaders of a kind of plot, that of its `piece_bounds`, and the layout of its buffers.
pub type PlotShaders<'a> = (&'static str, &'static str, &'a wgpu::BindGroupLayout);

pub struct CullPipelines {
    device: wgpu::Device,
    test_bgl: wgpu::BindGroupLayout,
    lists_bgl: wgpu::BindGroupLayout,
    farthest_bgl: [wgpu::BindGroupLayout; 2],
    sprites: Lazy,
    lines: Lazy,
    meshscatter: Lazy,
    mesh: Lazy,
    places: Lazy,
    lists: Lazy,
    mesh_places: Lazy,
    mesh_lists: Lazy,
    farthest: [Lazy; 2],
}

impl CullPipelines {
    pub fn new(device: &wgpu::Device, [sprites, lines, meshscatter, mesh]: [PlotShaders<'_>; 4]) -> Self {
        let layout = |entries: &[(u32, wgpu::BindingType)]| {
            let entries: Vec<_> = entries
                .iter()
                .map(|&(binding, ty)| wgpu::BindGroupLayoutEntry { binding, visibility: wgpu::ShaderStages::COMPUTE, ty, count: None })
                .collect();
            device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: Some("cull"), entries: &entries })
        };
        let buffer = |ty| wgpu::BindingType::Buffer { ty, has_dynamic_offset: false, min_binding_size: None };
        let read = buffer(wgpu::BufferBindingType::Storage { read_only: true });
        let write = buffer(wgpu::BufferBindingType::Storage { read_only: false });
        let texture = |sample_type, multisampled| wgpu::BindingType::Texture { sample_type, view_dimension: wgpu::TextureViewDimension::D2, multisampled };
        let level = texture(wgpu::TextureSampleType::Float { filterable: false }, false);
        let to = wgpu::BindingType::StorageTexture {
            access: wgpu::StorageTextureAccess::WriteOnly,
            format: wgpu::TextureFormat::R32Float,
            view_dimension: wgpu::TextureViewDimension::D2,
        };
        let test_bgl = layout(&[(0, buffer(wgpu::BufferBindingType::Uniform)), (1, level), (2, write), (3, write), (4, write)]);
        let lists_bgl = layout(&[(0, read), (1, read), (2, write), (3, write), (4, write), (5, write)]);
        let farthest_bgl = [layout(&[(0, texture(wgpu::TextureSampleType::Depth, true)), (1, to)]), layout(&[(1, to), (2, level)])];
        let test = |(code, bounds, bgl): PlotShaders<'_>| Lazy::new("cs_test", &[code, bounds, include_str!("shaders/cull.wgsl")], &[bgl, &test_bgl]);
        let (lists_code, farthest_code) = (include_str!("shaders/lists.wgsl"), include_str!("shaders/farthest.wgsl"));
        let mesh_lists = [lists_code, "const PLOT = 1;\n", include_str!("shaders/mesh_piece.wgsl"), include_str!("shaders/mesh_lists.wgsl")];
        Self {
            device: device.clone(),
            sprites: test(sprites),
            lines: test(lines),
            meshscatter: test(meshscatter),
            mesh: test(mesh),
            places: Lazy::new("cs_places", &[lists_code], &[&lists_bgl]),
            lists: Lazy::new("cs_lists", &[lists_code], &[&lists_bgl]),
            mesh_places: Lazy::new("cs_mesh_places", &mesh_lists, &[&lists_bgl]),
            mesh_lists: Lazy::new("cs_mesh_lists", &mesh_lists, &[&lists_bgl, mesh.2]),
            farthest: [Lazy::new("cs_first", &[farthest_code], &[&farthest_bgl[0]]), Lazy::new("cs_next", &[farthest_code], &[&farthest_bgl[1]])],
            test_bgl,
            lists_bgl,
            farthest_bgl,
        }
    }

    /// The pipelines that test the pieces of a plot and that count and list those to draw.
    fn of(&self, kind: PieceKind) -> [&wgpu::ComputePipeline; 3] {
        let pipelines = match kind {
            PieceKind::Sprites => [&self.sprites, &self.places, &self.lists],
            PieceKind::Lines => [&self.lines, &self.places, &self.lists],
            PieceKind::MeshScatter => [&self.meshscatter, &self.places, &self.lists],
            PieceKind::Mesh => [&self.mesh, &self.mesh_places, &self.mesh_lists],
        };
        pipelines.map(|pipeline| pipeline.get(&self.device))
    }

    /// Make the pipelines for a kind of plot.
    pub fn make_for(&self, kind: PieceKind) {
        self.of(kind);
        for pipeline in &self.farthest {
            pipeline.get(&self.device);
        }
    }

    /// The number of pipelines made so far.
    pub fn count(&self) -> usize {
        let plots = [&self.sprites, &self.lines, &self.meshscatter, &self.mesh, &self.places, &self.lists, &self.mesh_places, &self.mesh_lists];
        plots.into_iter().chain(&self.farthest).filter(|pipeline| pipeline.made.get().is_some()).count()
    }
}

/// The depth of the picture at smaller sizes, which `cull.wgsl` calls `farthest`.
pub struct Farthest {
    texture: wgpu::Texture,
    view: wgpu::TextureView,
    /// For each level, its size, and what `farthest.wgsl` reads and writes to make it.
    levels: Vec<([u32; 2], wgpu::BindGroup)>,
}

impl Farthest {
    pub fn new(device: &wgpu::Device, pipelines: &CullPipelines, depth: &wgpu::TextureView, width: u32, height: u32) -> Self {
        // With powers of two, a texel of each level covers exactly four of the level before.
        let size = [width, height].map(|side| side.div_ceil(2).next_power_of_two());
        let mip_level_count = size[0].max(size[1]).ilog2() + 1;
        let texture = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("farthest"),
            size: wgpu::Extent3d { width: size[0], height: size[1], depth_or_array_layers: 1 },
            mip_level_count,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::R32Float,
            usage: wgpu::TextureUsages::TEXTURE_BINDING | wgpu::TextureUsages::STORAGE_BINDING,
            view_formats: &[],
        });
        let views: Vec<_> = (0..mip_level_count)
            .map(|level| texture.create_view(&wgpu::TextureViewDescriptor { base_mip_level: level, mip_level_count: Some(1), ..Default::default() }))
            .collect();
        let levels = (0..views.len())
            .map(|level| {
                let texture = |binding, view| wgpu::BindGroupEntry { binding, resource: wgpu::BindingResource::TextureView(view) };
                let from = if level == 0 { texture(0, depth) } else { texture(2, &views[level - 1]) };
                let bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
                    label: Some("farthest"),
                    layout: &pipelines.farthest_bgl[level.min(1)],
                    entries: &[from, texture(1, &views[level])],
                });
                (size.map(|side| (side >> level).max(1)), bind_group)
            })
            .collect();
        let view = texture.create_view(&Default::default());
        Self { texture, view, levels }
    }

    pub fn encode(&self, encoder: &mut wgpu::CommandEncoder, pipelines: &CullPipelines) {
        let mut pass = encoder.begin_compute_pass(&wgpu::ComputePassDescriptor { label: Some("farthest"), timestamp_writes: None });
        for (level, ([width, height], bind_group)) in self.levels.iter().enumerate() {
            pass.set_pipeline(pipelines.farthest[level.min(1)].get(&pipelines.device));
            pass.set_bind_group(0, bind_group, &[]);
            pass.dispatch_workgroups(width.div_ceil(8), height.div_ceil(8), 1);
        }
    }

    pub fn destroy(&self) {
        self.texture.destroy();
    }
}

/// Which pieces of a plot are visible.
pub struct Culled {
    kind: PieceKind,
    count: u32,
    mesh: Option<MeshPieces>,
    transparent: bool,
    uniform_buf: wgpu::Buffer,
    bits: [wgpu::Buffer; 3],
    /// The pieces that were visible in the last frame, and those that are missing in this one.
    lists: [wgpu::Buffer; 2],
    draws: wgpu::Buffer,
    test: wgpu::BindGroup,
    make_lists: wgpu::BindGroup,
}

impl Culled {
    /// What is known from the last frame, `old`, stays if the plot still has the same number of pieces and,
    /// for a mesh, the same triangles in each piece.
    /// Otherwise all pieces count as visible, so the first frame draws them all.
    pub fn update(old: Option<Culled>, device: &wgpu::Device, queue: &wgpu::Queue, pipelines: &CullPipelines, farthest: &Farthest, pieces: &Pieces<'_>) -> Self {
        let [x, y, width, height] = pieces.viewport;
        let uniforms = CullUniforms {
            origin: [x, y],
            size: [width, height],
            mesh_low: pieces.mesh_box[0],
            count: pieces.count,
            mesh_high: pieces.mesh_box[1],
            levels: farthest.levels.len() as u32,
            transparent: u32::from(pieces.transparent),
            _pad: [0; 3],
        };
        if let Some(old) = old {
            // The lists of a mesh hold corners, so they are of no use to a mesh with other triangles.
            let same_mesh = match (&old.mesh, pieces.mesh) {
                (Some(old), Some(new)) => old == new,
                (old, new) => old.is_none() && new.is_none(),
            };
            if same_mesh && (old.kind, old.count, old.transparent) == (pieces.kind, pieces.count, pieces.transparent) {
                queue.write_buffer(&old.uniform_buf, 0, bytemuck::bytes_of(&uniforms));
                return old;
            }
            old.destroy();
        }
        let count = pieces.count;
        let words = count.div_ceil(32);
        let storage = wgpu::BufferUsages::STORAGE;
        let uniform_buf = create_buffer_with_data(device, queue, "cull_uniform", wgpu::BufferUsages::UNIFORM, bytemuck::bytes_of(&uniforms));
        let numbers = |label, usage, values: &[u32]| create_buffer_with_data(device, queue, label, usage, bytemuck::cast_slice(values));
        let ones = vec![u32::MAX; words as usize];
        let bits = [numbers("cull_visible", storage, &ones), numbers("cull_missing", storage, &ones), numbers("cull_counts", storage, &vec![0; 2 * count.div_ceil(GROUP) as usize])];
        // For a mesh, a list holds the corners of the triangles and is an index buffer.
        let (all, usage, draw) = match pieces.mesh {
            Some(mesh) => (mesh.corners.to_vec(), wgpu::BufferUsages::INDEX, [mesh.corners.len() as u32, 1, 0, 0, 0]),
            None => ((0..count).collect::<Vec<u32>>(), wgpu::BufferUsages::VERTEX, [pieces.vertices, count, 0, 0, 0]),
        };
        let lists = ["cull_visible_list", "cull_missing_list"].map(|label| numbers(label, storage | usage, &all));
        let draws = numbers("cull_draws", storage | wgpu::BufferUsages::INDIRECT | wgpu::BufferUsages::COPY_SRC, &[draw, draw].concat());
        let test = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("cull_test"),
            layout: &pipelines.test_bgl,
            entries: &[
                wgpu::BindGroupEntry { binding: 0, resource: uniform_buf.as_entire_binding() },
                wgpu::BindGroupEntry { binding: 1, resource: wgpu::BindingResource::TextureView(&farthest.view) },
                wgpu::BindGroupEntry { binding: 2, resource: bits[0].as_entire_binding() },
                wgpu::BindGroupEntry { binding: 3, resource: bits[1].as_entire_binding() },
                wgpu::BindGroupEntry { binding: 4, resource: bits[2].as_entire_binding() },
            ],
        });
        let buffers = [&bits[0], &bits[1], &bits[2], &lists[0], &lists[1], &draws];
        let entries: Vec<_> = buffers.iter().zip(0..).map(|(buffer, binding)| wgpu::BindGroupEntry { binding, resource: buffer.as_entire_binding() }).collect();
        let make_lists = device.create_bind_group(&wgpu::BindGroupDescriptor { label: Some("cull_lists"), layout: &pipelines.lists_bgl, entries: &entries });
        Self { kind: pieces.kind, count, mesh: pieces.mesh.cloned(), transparent: pieces.transparent, uniform_buf, bits, lists, draws, test, make_lists }
    }

    /// Test the pieces against the picture so far. `plot` holds the buffers of the plot.
    pub fn encode(&self, pass: &mut wgpu::ComputePass<'_>, pipelines: &CullPipelines, plot: &wgpu::BindGroup) {
        let groups = self.count.div_ceil(GROUP);
        let [test, places, lists] = pipelines.of(self.kind);
        pass.set_pipeline(test);
        pass.set_bind_group(0, plot, &[]);
        pass.set_bind_group(1, &self.test, &[]);
        pass.dispatch_workgroups(groups, 1, 1);
        pass.set_pipeline(places);
        pass.set_bind_group(0, &self.make_lists, &[]);
        pass.dispatch_workgroups(1, 1, 1);
        // Only the lists of a mesh read the plot: they copy the corners of its triangles.
        if self.kind == PieceKind::Mesh {
            pass.set_bind_group(1, plot, &[]);
        }
        pass.set_pipeline(lists);
        pass.dispatch_workgroups(groups, 1, 1);
    }

    pub fn transparent(&self) -> bool {
        self.transparent
    }

    /// The pieces that were visible in the last frame, for the first part of a frame, or those that are missing.
    pub fn list(&self, missing: bool) -> (&wgpu::Buffer, &wgpu::Buffer, u64) {
        let which = usize::from(missing);
        (&self.lists[which], &self.draws, which as u64 * DRAW)
    }

    /// How many pieces count as visible after the last frame, and how many there are. For a mesh, their corners.
    #[cfg(test)]
    pub fn count_drawn(&self, device: &wgpu::Device, queue: &wgpu::Queue) -> [u32; 2] {
        let copy = device.create_buffer(&wgpu::BufferDescriptor { label: None, size: DRAW, usage: wgpu::BufferUsages::MAP_READ | wgpu::BufferUsages::COPY_DST, mapped_at_creation: false });
        let mut encoder = device.create_command_encoder(&Default::default());
        encoder.copy_buffer_to_buffer(&self.draws, 0, &copy, 0, DRAW);
        queue.submit([encoder.finish()]);
        copy.map_async(wgpu::MapMode::Read, .., |result| result.unwrap());
        device.poll(wgpu::PollType::wait_indefinitely()).unwrap();
        let draw: Vec<u32> = bytemuck::pod_collect_to_vec(&copy.get_mapped_range(..).unwrap());
        self.mesh.as_ref().map_or([draw[1], self.count], |mesh| [draw[0], mesh.corners.len() as u32])
    }

    pub fn destroy(&self) {
        for buffer in self.bits.iter().chain(&self.lists).chain([&self.uniform_buf, &self.draws]) {
            buffer.destroy();
        }
    }
}

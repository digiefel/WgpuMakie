//! Transparent plots. They are drawn after the opaque ones into textures that add them up, so their order
//! doesn't matter (weighted blended order-independent transparency), and then mixed into the picture:
//!
//! ```text
//! markers, lines and text ──▶ one sample for each pixel   ──┐
//!                                                           ├──▶ mixed into the picture
//! meshes and volumes      ──▶ four samples for each pixel ──┘
//! ```
//!
//! Adding a colour costs the graphics card time for each sample. The shaders of markers, lines and text
//! work out how much of a pixel they cover, so their edges are smooth with a single sample. The edge of a
//! triangle is smooth only with several.
//!
//! An opaque line in front of transparent markers may cover only some of the four samples of a pixel, and
//! the markers must not cover those. So each marker, line and letter compares its depth with that of all
//! four samples, and the texture for how much shows through has a number for each of them.

use std::sync::OnceLock;
use wgpu::{BlendComponent, BlendFactor, BlendOperation, BlendState, ColorTargetState, ColorWrites, TextureFormat};

const ACCUM: TextureFormat = TextureFormat::Rgba16Float;
/// Its four numbers belong to the four samples of a pixel.
const REVEAL: TextureFormat = TextureFormat::Rgba8Unorm;

/// How a transparent plot adds to the two textures: its colour to the sum, and how much it lets through as a factor.
pub fn targets() -> [Option<ColorTargetState>; 2] {
    targets_with(ColorWrites::ALL)
}

fn targets_with(write_mask: ColorWrites) -> [Option<ColorTargetState>; 2] {
    let both = |src_factor, dst_factor| BlendComponent { src_factor, dst_factor, operation: BlendOperation::Add };
    let sum = both(BlendFactor::One, BlendFactor::One);
    [
        Some(ColorTargetState { format: ACCUM, blend: Some(BlendState { color: sum, alpha: sum }), write_mask }),
        Some(ColorTargetState {
            format: REVEAL,
            blend: Some(BlendState { color: both(BlendFactor::Zero, BlendFactor::OneMinusSrc), alpha: both(BlendFactor::Zero, BlendFactor::OneMinusSrcAlpha) }),
            write_mask,
        }),
    ]
}

/// The second group of what the shaders of markers, lines and text read: the depth of the opaque plots.
pub fn depth_layout(device: &wgpu::Device) -> wgpu::BindGroupLayout {
    textures_layout(device, &[(wgpu::TextureSampleType::Depth, true)])
}

fn textures_layout(device: &wgpu::Device, textures: &[(wgpu::TextureSampleType, bool)]) -> wgpu::BindGroupLayout {
    let entries: Vec<_> = textures
        .iter()
        .zip(0..)
        .map(|(&(sample_type, multisampled), binding)| wgpu::BindGroupLayoutEntry {
            binding,
            visibility: wgpu::ShaderStages::FRAGMENT,
            ty: wgpu::BindingType::Texture { sample_type, view_dimension: wgpu::TextureViewDimension::D2, multisampled },
            count: None,
        })
        .collect();
    device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor { label: Some("oit"), entries: &entries })
}

/// The pipelines are made at their first use, because compiling one can take a second.
pub struct OitPipelines {
    device: wgpu::Device,
    color_format: TextureFormat,
    samples: u32,
    mix_bgl: wgpu::BindGroupLayout,
    mix_flat: OnceLock<wgpu::RenderPipeline>,
    mix_meshes: OnceLock<wgpu::RenderPipeline>,
    depth_bgl: wgpu::BindGroupLayout,
    copy_depth: OnceLock<wgpu::RenderPipeline>,
}

impl OitPipelines {
    pub fn new(device: &wgpu::Device, color_format: TextureFormat, samples: u32) -> Self {
        let color = wgpu::TextureSampleType::Float { filterable: false };
        let mix_bgl = textures_layout(device, &[(color, false), (color, false), (color, true), (color, true)]);
        Self {
            device: device.clone(),
            color_format,
            samples,
            mix_bgl,
            mix_flat: OnceLock::new(),
            mix_meshes: OnceLock::new(),
            depth_bgl: depth_layout(device),
            copy_depth: OnceLock::new(),
        }
    }

    fn mix(&self, has_meshes: bool) -> &wgpu::RenderPipeline {
        let (made, entry_point) = if has_meshes { (&self.mix_meshes, "fs_meshes") } else { (&self.mix_flat, "fs_flat") };
        made.get_or_init(|| {
            let picture = [Some(ColorTargetState { format: self.color_format, blend: Some(BlendState::ALPHA_BLENDING), write_mask: ColorWrites::ALL })];
            self.pipeline(include_str!("shaders/oit.wgsl"), entry_point, &self.mix_bgl, &picture, None, self.samples)
        })
    }

    fn copy_depth(&self) -> &wgpu::RenderPipeline {
        self.copy_depth.get_or_init(|| {
            let always = wgpu::DepthStencilState {
                format: TextureFormat::Depth32Float,
                depth_write_enabled: Some(true),
                depth_compare: Some(wgpu::CompareFunction::Always),
                stencil: Default::default(),
                bias: Default::default(),
            };
            self.pipeline(include_str!("shaders/oit_depth.wgsl"), "fs_main", &self.depth_bgl, &targets_with(ColorWrites::empty()), Some(always), 1)
        })
    }

    fn pipeline(
        &self,
        code: &str,
        entry_point: &str,
        bgl: &wgpu::BindGroupLayout,
        targets: &[Option<ColorTargetState>],
        depth_stencil: Option<wgpu::DepthStencilState>,
        count: u32,
    ) -> wgpu::RenderPipeline {
        let module = self.device.create_shader_module(wgpu::ShaderModuleDescriptor { label: Some("oit"), source: wgpu::ShaderSource::Wgsl(code.into()) });
        let layout = self.device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor { label: Some("oit"), bind_group_layouts: &[Some(bgl)], immediate_size: 0 });
        self.device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some(entry_point),
            layout: Some(&layout),
            vertex: wgpu::VertexState { module: &module, entry_point: Some("vs_main"), buffers: &[], compilation_options: Default::default() },
            fragment: Some(wgpu::FragmentState { module: &module, entry_point: Some(entry_point), targets, compilation_options: Default::default() }),
            primitive: Default::default(),
            depth_stencil,
            multisample: wgpu::MultisampleState { count, ..Default::default() },
            multiview_mask: None,
            cache: None,
        })
    }

    /// Make the pipelines, for a picture with or without transparent meshes.
    pub fn make(&self, has_meshes: bool) {
        self.mix(has_meshes);
        self.copy_depth();
    }

    /// The number of pipelines made so far.
    pub fn count(&self) -> usize {
        [&self.mix_flat, &self.mix_meshes, &self.copy_depth].into_iter().filter(|pipeline| pipeline.get().is_some()).count()
    }
}

/// The two textures that a kind of transparent plot adds to.
struct Sums {
    textures: [wgpu::Texture; 2],
    views: [wgpu::TextureView; 2],
}

/// The textures for a picture of `size` pixels.
pub struct OitTargets {
    size: [u32; 2],
    has_meshes: bool,
    flat: Sums,
    /// A single pixel if no transparent plot has meshes.
    meshes: Sums,
    flat_depth: (wgpu::Texture, wgpu::TextureView),
    depth: wgpu::BindGroup,
    mix: wgpu::BindGroup,
}

impl OitTargets {
    /// The textures of the last frame, `old`, if they fit. `depth` is that of the opaque plots.
    pub fn update(old: Option<Self>, device: &wgpu::Device, pipelines: &OitPipelines, depth: &wgpu::TextureView, size: [u32; 2], samples: u32, has_meshes: bool) -> Self {
        if let Some(old) = old {
            if old.size == size && old.has_meshes == has_meshes {
                return old;
            }
            old.destroy();
        }
        let texture = |[width, height]: [u32; 2], format, sample_count| {
            let texture = device.create_texture(&wgpu::TextureDescriptor {
                label: Some("oit"),
                size: wgpu::Extent3d { width, height, depth_or_array_layers: 1 },
                mip_level_count: 1,
                sample_count,
                dimension: wgpu::TextureDimension::D2,
                format,
                usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::TEXTURE_BINDING,
                view_formats: &[],
            });
            let view = texture.create_view(&Default::default());
            (texture, view)
        };
        let sums = |size, samples| {
            let [(accum, accum_view), (reveal, reveal_view)] = [ACCUM, REVEAL].map(|format| texture(size, format, samples));
            Sums { textures: [accum, reveal], views: [accum_view, reveal_view] }
        };
        let (flat, meshes) = (sums(size, 1), sums(if has_meshes { size } else { [1, 1] }, samples));
        let bind = |layout, views: &[&wgpu::TextureView]| {
            let entries: Vec<_> = views.iter().zip(0..).map(|(view, binding)| wgpu::BindGroupEntry { binding, resource: wgpu::BindingResource::TextureView(view) }).collect();
            device.create_bind_group(&wgpu::BindGroupDescriptor { label: Some("oit"), layout, entries: &entries })
        };
        let mix = bind(&pipelines.mix_bgl, &[&flat.views[0], &flat.views[1], &meshes.views[0], &meshes.views[1]]);
        let depth = bind(&pipelines.depth_bgl, &[depth]);
        Self { size, has_meshes, flat, meshes, flat_depth: texture(size, TextureFormat::Depth32Float, 1), depth, mix }
    }

    fn pass<'a>(encoder: &'a mut wgpu::CommandEncoder, sums: &Sums, depth: &wgpu::TextureView, load_depth: bool) -> wgpu::RenderPass<'a> {
        let attachment = |view, clear| {
            Some(wgpu::RenderPassColorAttachment {
                view,
                depth_slice: None,
                resolve_target: None,
                ops: wgpu::Operations { load: wgpu::LoadOp::Clear(clear), store: wgpu::StoreOp::Store },
            })
        };
        encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
            label: Some("transparent plots"),
            color_attachments: &[attachment(&sums.views[0], wgpu::Color::TRANSPARENT), attachment(&sums.views[1], wgpu::Color::WHITE)],
            depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                view: depth,
                depth_ops: Some(wgpu::Operations {
                    load: if load_depth { wgpu::LoadOp::Load } else { wgpu::LoadOp::Clear(1.0) },
                    store: wgpu::StoreOp::Discard,
                }),
                stencil_ops: None,
            }),
            ..Default::default()
        })
    }

    /// Start the pass that adds up markers, lines and text.
    pub fn flat_pass<'a>(&self, encoder: &'a mut wgpu::CommandEncoder, pipelines: &OitPipelines) -> wgpu::RenderPass<'a> {
        let mut pass = Self::pass(encoder, &self.flat, &self.flat_depth.1, false);
        pass.set_pipeline(pipelines.copy_depth());
        pass.set_bind_group(0, &self.depth, &[]);
        pass.draw(0..3, 0..1);
        pass.set_bind_group(1, &self.depth, &[]);
        pass
    }

    /// Start the pass that adds up meshes and volumes, if the picture has any. `depth` is that of the opaque plots.
    pub fn mesh_pass<'a>(&self, encoder: &'a mut wgpu::CommandEncoder, depth: &wgpu::TextureView) -> Option<wgpu::RenderPass<'a>> {
        self.has_meshes.then(|| Self::pass(encoder, &self.meshes, depth, true))
    }

    /// Mix the sums into the picture.
    pub fn mix(&self, pass: &mut wgpu::RenderPass<'_>, pipelines: &OitPipelines) {
        pass.set_pipeline(pipelines.mix(self.has_meshes));
        pass.set_bind_group(0, &self.mix, &[]);
        pass.draw(0..3, 0..1);
    }

    pub fn destroy(&self) {
        for texture in self.flat.textures.iter().chain(&self.meshes.textures).chain([&self.flat_depth.0]) {
            texture.destroy();
        }
    }
}

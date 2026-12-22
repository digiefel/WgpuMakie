//! Give the pieces of flat plots depths that follow the order of drawing. In a 2D axis, all plots usually have
//! the same depth, and a marker covers the ones before it because it is drawn later. `cull.rs` compares only
//! depths, so without this file it would find nothing hidden there.
//!
//! The pieces of all plots that share an axis are numbered from the back to the front. Such a number is a
//! *layer*, and `layers.wgsl` turns it into a depth:
//!
//! ```text
//! drawn first ─────────────────────────────────────────────▶ drawn last
//! ┌──────────────────┬──────────────────────────────┬──────────────┐
//! │ grid: 12 lines   │ scatter: 1,000,000 markers   │ text: 9 signs│
//! │ layers 0 to 11   │ layers 12 to 1,000,011       │ 1,000,012 on │
//! └──────────────────┴──────────────────────────────┴──────────────┘
//! farthest ─────────────────────────────────────────────────▶ nearest
//! ```
//!
//! This is done only for an axis with a plot of enough pieces for `cull.rs`, and only if all of its plots are
//! flat. A mesh scatter plot in a 2D axis is not, because its meshes have a height. Such an axis still looks right,
//! but takes longer, as `cull.rs` explains.

use crate::cull::is_large;
use crate::gpu_resources::CachedPlotGpu;
use crate::renderer::{segment_count, WgpuRenderer};
use crate::uniforms::{LinesUniforms, MeshUniforms, SpritesUniforms};
use std::collections::HashMap;
use std::mem::offset_of;
use wgpu_makie_proto::PrimitiveKind;
use wgpu_makie_scene::{PlotEntry, SceneGraph};

/// The number of layers that `layers.wgsl` has depths for.
const MOST_LAYERS: u32 = 200_000_000;

/// The layer of the first piece of a plot, and the depth that all of its pieces have without layers.
#[derive(Clone, Copy)]
pub struct Layers {
    first: u32,
    depth: f32,
}

impl WgpuRenderer {
    /// The layers of the plots of each axis that needs them, for a picture of `w` x `h` pixels.
    pub(crate) fn find_layers(&self, graph: &SceneGraph, w: u32, h: u32) -> HashMap<u64, Layers> {
        graph.scene_render_groups().iter().filter_map(|scenes| self.layers_of(graph, scenes, w, h)).flatten().collect()
    }

    /// The layers of the plots of `scenes`, which are drawn with one depth buffer, or `None` if they need none.
    fn layers_of(&self, graph: &SceneGraph, scenes: &[u64], w: u32, h: u32) -> Option<Vec<(u64, Layers)>> {
        let mut plots = Vec::new();
        for scene in scenes.iter().filter_map(|id| graph.scenes.get(id)) {
            let shows = self.scene_viewport_and_scissor(graph, scene, w, h).is_some();
            let scene = &scene.state;
            if scene.visible && shows {
                let entries = graph.plot_order.iter().map(|&pid| (pid, &graph.plots[&pid]));
                plots.extend(entries.filter(|(_, entry)| entry.payload.scene_id == scene.id && entry.payload.visible).map(|(pid, entry)| (pid, entry, scene)));
            }
        }
        let hides_parts = |entry: &PlotEntry| {
            is_large(&entry.payload.primitive, true) && (entry.is_opaque() || entry.payload.transparency)
        };
        if !plots.iter().any(|(_, entry, _)| hides_parts(entry)) {
            return None;
        }
        let mut flat = Vec::with_capacity(plots.len());
        for (pid, entry, scene) in plots {
            let count = match &self.cache.plots.get(&pid)?.gpu {
                CachedPlotGpu::Sprites { instance_count, .. } => *instance_count,
                CachedPlotGpu::Lines { uploaded_idx_count, .. } => {
                    segment_count(*uploaded_idx_count, matches!(&entry.payload.primitive, PrimitiveKind::Lines(line) if line.is_segments))
                }
                // A mesh is drawn whole, so its triangles keep their order without layers of their own.
                CachedPlotGpu::Mesh { .. } => 1,
                _ => return None,
            };
            flat.push((pid, count, entry.flat_depth(scene)?, entry.payload.transparency));
        }
        // From the back to the front. Transparent plots are drawn after the others, so they are in front of
        // those at the same depth. The sort keeps the order of drawing where these two are equal.
        flat.sort_by(|a, b| b.2.total_cmp(&a.2).then(a.3.cmp(&b.3)));
        let mut next = 0u32;
        let mut layers = Vec::with_capacity(flat.len());
        for (pid, count, depth, _) in flat {
            layers.push((pid, Layers { first: next, depth }));
            next = next.checked_add(count).filter(|&next| next <= MOST_LAYERS)?;
        }
        Some(layers)
    }

    /// Tell the shaders the layers of the plots.
    pub(crate) fn write_layers(&mut self, queue: &wgpu::Queue) {
        for (pid, layers) in &self.layers {
            let Some(rec) = self.cache.plots.get_mut(pid) else { continue };
            let (buffer, first, depth) = match &rec.gpu {
                CachedPlotGpu::Sprites { uniform_buf, .. } => (uniform_buf, offset_of!(SpritesUniforms, first_layer), offset_of!(SpritesUniforms, flat_depth)),
                CachedPlotGpu::Lines { uniform_buf, .. } => (uniform_buf, offset_of!(LinesUniforms, first_layer), offset_of!(LinesUniforms, flat_depth)),
                CachedPlotGpu::Mesh { uniform_buf, .. } => (uniform_buf, offset_of!(MeshUniforms, first_layer), offset_of!(MeshUniforms, flat_depth)),
                _ => continue,
            };
            // The copy in `uniforms` changes too, so that a plot without layers in the next frame gets new uniforms.
            for (offset, bytes) in [(first, layers.first.to_le_bytes()), (depth, layers.depth.to_le_bytes())] {
                queue.write_buffer(buffer, offset as u64, &bytes);
                rec.uniforms[offset..offset + 4].copy_from_slice(&bytes);
            }
        }
    }
}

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
//! With these depths, opaque plots can be drawn in any order. Plots with soft edges or half-transparent colours,
//! such as text, mix with what is behind them, so they are drawn after all opaque plots, from the back to
//! the front.
//!
//! The triangles of one polygon share a layer. If a polygon that `cull.rs` cuts into pieces overlaps itself, and only
//! part of it was visible in the last frame, the wrong part can be on top for one frame.
//!
//! This is done only for an axis with a plot of enough pieces for `cull.rs`, and only if all of its plots are
//! flat. A mesh scatter plot in a 2D axis is not, because its meshes have a height.

use crate::cull::pieces_of;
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
        for scene in scenes.iter().filter_map(|id| graph.scenes.get(id)).map(|node| &node.state) {
            if scene.visible && self.scene_viewport_and_scissor(graph, scene, w, h).is_some() {
                let entries = graph.plot_order.iter().map(|&pid| (pid, &graph.plots[&pid]));
                plots.extend(entries.filter(|(_, entry)| entry.payload.scene_id == scene.id && entry.payload.visible).map(|(pid, entry)| (pid, entry, scene)));
            }
        }
        let is_large = |entry: &PlotEntry| {
            pieces_of(&entry.payload.primitive).is_some_and(|(kind, count)| count >= kind.fewest()) && (entry.is_opaque() || entry.payload.transparency)
        };
        if !plots.iter().any(|(_, entry, _)| is_large(entry)) {
            return None;
        }
        let mut flat = Vec::with_capacity(plots.len());
        for (pid, entry, scene) in plots {
            let count = match &self.cache.plots.get(&pid)?.gpu {
                CachedPlotGpu::Sprites { instance_count, .. } => *instance_count,
                CachedPlotGpu::Lines { uploaded_idx_count, .. } => {
                    segment_count(*uploaded_idx_count, matches!(&entry.payload.primitive, PrimitiveKind::Lines(line) if line.is_segments))
                }
                // Without an order of its own, the whole mesh is one piece.
                CachedPlotGpu::Mesh { layers, .. } => layers.unwrap_or(1),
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
    pub(crate) fn write_layers(&self, queue: &wgpu::Queue) {
        for (pid, layers) in &self.layers {
            let (buffer, first, depth) = match self.cache.plots.get(pid).map(|rec| &rec.gpu) {
                Some(CachedPlotGpu::Sprites { uniform_buf, .. }) => (uniform_buf, offset_of!(SpritesUniforms, first_layer), offset_of!(SpritesUniforms, flat_depth)),
                Some(CachedPlotGpu::Lines { uniform_buf, .. }) => (uniform_buf, offset_of!(LinesUniforms, first_layer), offset_of!(LinesUniforms, flat_depth)),
                Some(CachedPlotGpu::Mesh { uniform_buf, .. }) => (uniform_buf, offset_of!(MeshUniforms, first_layer), offset_of!(MeshUniforms, flat_depth)),
                _ => continue,
            };
            queue.write_buffer(buffer, first as u64, &layers.first.to_le_bytes());
            queue.write_buffer(buffer, depth as u64, &layers.depth.to_le_bytes());
        }
    }

    /// Whether a plot has layers and mixes with what is behind it.
    pub(crate) fn is_soft_layer(&self, pid: u64, entry: &PlotEntry) -> bool {
        !entry.payload.transparency && !entry.is_opaque() && self.layers.contains_key(&pid)
    }
}

//! The *atlas*: the shapes of all letters and of custom markers, side by side in one large picture. Each of its
//! numbers is the distance to the edge of the shape, and `sprites.wgsl` draws the shape from these distances.
//!
//! The atlas is a buffer, because Safari takes long to compile a shader that reads a texture.

use crate::gpu_resources::decode_atlas_patch_f16_bytes;
use wgpu_makie_proto::GlyphAtlasPatch;

/// The buffer has as many rows as the shapes so far need: Makie's atlas has 2048 rows, and most figures use few.
pub struct Atlas {
    width: u32,
    /// The same numbers as in the buffer, each a 16-bit float. A write to a buffer changes at least two of them,
    /// so the neighbors of a new shape are written again.
    distances: Vec<u16>,
    buffer: wgpu::Buffer,
}

impl Atlas {
    pub fn new(device: &wgpu::Device, width: u32) -> Self {
        // An even width, so that each row starts at a multiple of 4 bytes.
        let width = width.max(16).next_multiple_of(2);
        Self { width, distances: Vec::new(), buffer: create_buffer(device, width, 1) }
    }

    pub fn width(&self) -> u32 {
        self.width
    }

    pub fn buffer(&self) -> &wgpu::Buffer {
        &self.buffer
    }

    /// Add new shapes. Returns whether they needed a larger buffer, which every plot then has to use.
    pub fn add(&mut self, device: &wgpu::Device, queue: &wgpu::Queue, patches: impl Iterator<Item = GlyphAtlasPatch>) -> bool {
        let width = self.width as usize;
        let mut changed: Option<[usize; 2]> = None;
        for patch in patches {
            let bytes = decode_atlas_patch_f16_bytes(&patch.data);
            let [x, y, w, h] = [patch.x, patch.y, patch.width, patch.height].map(|side| side as usize);
            if w == 0 || h == 0 || x + w > width || bytes.len() != w * h * 2 {
                continue;
            }
            if self.distances.len() < (y + h) * width {
                self.distances.resize((y + h) * width, 0);
            }
            for (row, values) in bytes.chunks_exact(w * 2).enumerate() {
                let start = (y + row) * width + x;
                for (distance, value) in self.distances[start..start + w].iter_mut().zip(values.chunks_exact(2)) {
                    *distance = u16::from_le_bytes([value[0], value[1]]);
                }
            }
            let [first, end] = changed.unwrap_or([y, y + h]);
            changed = Some([first.min(y), end.max(y + h)]);
        }
        let Some([first, end]) = changed else { return false };
        let grows = self.buffer.size() < (self.distances.len() * 2) as u64;
        if grows {
            self.buffer.destroy();
            self.buffer = create_buffer(device, self.width, (self.distances.len() / width).next_power_of_two() as u32);
        }
        let first = if grows { 0 } else { first };
        let end = if grows { self.distances.len() / width } else { end };
        queue.write_buffer(&self.buffer, (first * width * 2) as u64, bytemuck::cast_slice(&self.distances[first * width..end * width]));
        grows
    }

    pub fn destroy(&self) {
        self.buffer.destroy();
    }
}

fn create_buffer(device: &wgpu::Device, width: u32, rows: u32) -> wgpu::Buffer {
    device.create_buffer(&wgpu::BufferDescriptor {
        label: Some("atlas"),
        size: u64::from(width) * u64::from(rows) * 2,
        usage: wgpu::BufferUsages::STORAGE | wgpu::BufferUsages::COPY_DST,
        mapped_at_creation: false,
    })
}

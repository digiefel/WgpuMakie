//! Images too large to send whole, drawn from a pyramid of tiles.
//!
//! A `TiledImage` plot holds only the size of its image and the rectangle that the image covers.
//! Before each frame, [`SceneGraph::update_tiles`] picks the level of the pyramid whose pixels are
//! no larger than the pixels of the screen, lists the tiles of that level that cover the visible
//! part of the image, and asks for those it lacks. Whoever stands behind the viewer, Julia or the
//! JavaScript of a web page, answers with `ServerMessage::Tile`, and [`SceneGraph::add_tile`]
//! keeps the tile.
//!
//! The viewer draws each tile that it holds as a mesh plot of its own, with the tile as the texture,
//! coarser levels first. So while the tiles of a new zoom are on their way, the coarser tiles that
//! the viewer already holds fill their place, and the image never goes blank. The tile of the
//! coarsest level, which holds the whole image, is asked for first and never dropped.
//!
//! The viewer keeps the tiles that it draws, and at most [`KEPT_TILES`] tiles more, dropping first
//! those unused for the longest. So its memory depends on the size of the screen, not of the image.

use crate::scene::{PlotEntry, SceneGraph};
use glam::{Mat4, Vec4};
use std::collections::{HashMap, HashSet};
use wgpu_makie_proto::{
    ColorSource, MeshData, PlotPayload, PrimitiveKind, TextureFormatKind, TiledImageData,
    TypedBuffer,
};

/// The tiles that the viewer keeps beyond those that it draws, so that panning back, or zooming
/// back out, finds its tiles without asking again: 256 tiles of 256 × 256 colors are 64 MiB.
pub const KEPT_TILES: usize = 256;

/// The requests that may wait for an answer at once, for each image. More would make Julia work on
/// tiles that a fast zoom has already left behind.
pub const PENDING_TILES: usize = 16;

/// A tile: its level in the pyramid, 0 at full resolution, and its column and row in that level.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, PartialOrd, Ord)]
pub struct TileKey {
    pub level: u32,
    pub column: u32,
    pub row: u32,
}

/// The pyramid of one image: its size at each level, and how many tiles each level has.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Pyramid {
    pub size: [u32; 2],
    pub tile_size: u32,
}

impl Pyramid {
    pub fn new(image: &TiledImageData) -> Self {
        Self { size: [image.size[0].max(1), image.size[1].max(1)], tile_size: image.tile_size.max(1) }
    }

    /// The width and height of the image at `level`, rounded up.
    pub fn level_size(&self, level: u32) -> [u32; 2] {
        self.size.map(|n| n.div_ceil(1u32 << level.min(31)).max(1))
    }

    /// The coarsest level: the first whose whole image fits in one tile.
    pub fn top_level(&self) -> u32 {
        let mut level = 0;
        while self.level_size(level).iter().any(|&n| n > self.tile_size) {
            level += 1;
        }
        level
    }

    /// The columns and rows of tiles in `level`.
    pub fn tile_counts(&self, level: u32) -> [u32; 2] {
        self.level_size(level).map(|n| n.div_ceil(self.tile_size))
    }

    /// The pixels of `tile` in its level, `[x0, y0, x1, y1]`, from the top left corner.
    pub fn tile_pixels(&self, tile: TileKey) -> [u32; 4] {
        let [w, h] = self.level_size(tile.level);
        let t = self.tile_size;
        let x0 = (tile.column * t).min(w);
        let y0 = (tile.row * t).min(h);
        [x0, y0, (x0 + t).min(w), (y0 + t).min(h)]
    }

    /// The part of the whole image that `tile` covers, as fractions of its width and height,
    /// `[x0, y0, x1, y1]` from the top left corner. A pixel of a level covers `2^level` pixels of
    /// the full image, and the last one of a row or column ends at the edge of the image.
    pub fn tile_fractions(&self, tile: TileKey) -> [f64; 4] {
        let [x0, y0, x1, y1] = self.tile_pixels(tile);
        let scale = (1u64 << tile.level.min(31)) as f64;
        let fx = |p: u32| (p as f64 * scale).min(self.size[0] as f64) / self.size[0] as f64;
        let fy = |p: u32| (p as f64 * scale).min(self.size[1] as f64) / self.size[1] as f64;
        [fx(x0), fy(y0), fx(x1), fy(y1)]
    }

    /// The tiles of `level` that cover the fractions `[x0, y0, x1, y1]` of the image, from the top
    /// left corner, nearest to the middle of that part first.
    pub fn tiles_covering(&self, level: u32, part: [f64; 4]) -> Vec<TileKey> {
        let [w, h] = self.level_size(level);
        let [columns, rows] = self.tile_counts(level);
        let t = self.tile_size as f64;
        let first = |f: f64, n: u32, count: u32| ((f * n as f64 / t).floor().max(0.0) as u32).min(count - 1);
        let last = |f: f64, n: u32, count: u32| (((f * n as f64 / t).ceil() as u32).max(1) - 1).min(count - 1);
        let (c0, c1) = (first(part[0], w, columns), last(part[2], w, columns));
        let (r0, r1) = (first(part[1], h, rows), last(part[3], h, rows));
        let mut tiles: Vec<TileKey> = (r0..=r1)
            .flat_map(|row| (c0..=c1).map(move |column| TileKey { level, column, row }))
            .collect();
        let middle = [(part[0] + part[2]) / 2.0, (part[1] + part[3]) / 2.0];
        let distance = |k: &TileKey| {
            let [x0, y0, x1, y1] = self.tile_fractions(*k);
            let (dx, dy) = ((x0 + x1) / 2.0 - middle[0], (y0 + y1) / 2.0 - middle[1]);
            dx * dx + dy * dy
        };
        tiles.sort_by(|a, b| distance(a).total_cmp(&distance(b)));
        tiles
    }
}

/// What the viewer knows of the tiles of one image.
#[derive(Debug, Default)]
pub struct TileState {
    /// The tiles held, with the id of the mesh plot that draws each one, and the frame that last
    /// drew it.
    held: HashMap<TileKey, (u64, u64)>,
    /// The tiles asked for and not yet arrived.
    pending: HashSet<TileKey>,
    /// The tiles that Julia could not give, which the viewer asks for no more.
    failed: HashSet<TileKey>,
    /// The pyramid and the `content` of the image whose tiles these are: tiles of other pixels
    /// are dropped.
    image: Option<(Pyramid, u64)>,
    /// The revision of the image's plot that the tiles' plots follow.
    revision: u64,
}

impl TileState {
    /// The tiles held.
    pub fn held_count(&self) -> usize {
        self.held.len()
    }
}

/// The ids of the mesh plots that draw tiles have this bit set, and Julia's ids are hashes, so the
/// two meet with a chance of one in 2^63 for each pair.
const TILE_PLOT_BIT: u64 = 1 << 63;

impl SceneGraph {
    /// Whether `plot_id` is a mesh plot that the viewer made to draw a tile of a `TiledImage`.
    pub fn is_tile_plot(&self, plot_id: u64) -> bool {
        plot_id & TILE_PLOT_BIT != 0 && self.plots.get(&plot_id).is_some_and(|e| e.tile_of.is_some())
    }

    /// Choose the tiles of each `TiledImage` for the view as it is now: show those held that
    /// cover the visible part, coarse levels first, ask for those missing, and drop those unused
    /// for the longest. The requests wait in `tile_requests` for the host to send them.
    pub fn update_tiles(&mut self) {
        self.tile_frame += 1;
        let frame = self.tile_frame;
        let images: Vec<(u64, TiledImageData)> = self
            .plot_order
            .iter()
            .filter_map(|id| match &self.plots.get(id)?.payload.primitive {
                PrimitiveKind::TiledImage(image) => Some((*id, image.clone())),
                _ => None,
            })
            .collect();
        // Forget the tiles of images that are gone.
        let gone: Vec<u64> = self.tiles.keys().copied().filter(|id| !self.plots.contains_key(id)).collect();
        for id in gone {
            self.drop_image_tiles(id);
        }
        let mut changed = false;
        for (plot_id, image) in images {
            changed |= self.update_image_tiles(plot_id, &image, frame);
        }
        if changed {
            self.rebuild_plot_order();
            self.revision += 1;
        }
    }

    /// Keep `tile` of the `TiledImage` plot `plot_id`, with `width × height` pixels in `data`;
    /// an empty tile tells that Julia could not give it. Gives whether the viewer kept it.
    pub fn add_tile(&mut self, plot_id: u64, tile: TileKey, width: u32, height: u32, data: TypedBuffer) -> bool {
        let Some(entry) = self.plots.get(&plot_id) else { return false };
        let PrimitiveKind::TiledImage(image) = &entry.payload.primitive else { return false };
        let pyramid = Pyramid::new(image);
        let Some(state) = self.tiles.get_mut(&plot_id) else { return false };
        state.pending.remove(&tile);
        if state.image != Some((pyramid, image.content)) || state.held.contains_key(&tile) {
            return false;
        }
        let texels = width as usize * height as usize;
        let expected = match image.format {
            TextureFormatKind::Rgba8 => texels * 4,
            TextureFormatKind::R32f => texels * 4,
        };
        if texels == 0 || data.bytes.len() != expected {
            state.failed.insert(tile);
            return false;
        }
        let payload = tile_payload(&entry.payload, image, &pyramid, tile, width, height, data);
        self.next_tile_plot += 1;
        let id = TILE_PLOT_BIT | self.next_tile_plot;
        state.held.insert(tile, (id, 0));
        self.revision += 1;
        let rank = pyramid.top_level() + 1 - tile.level.min(pyramid.top_level());
        self.plots.insert(
            id,
            PlotEntry {
                payload: PlotPayload { id, visible: false, ..payload },
                line_lod: None,
                scatter_lod: None,
                revision: self.revision,
                tile_of: Some((plot_id, rank)),
            },
        );
        self.rebuild_plot_order();
        true
    }

    /// Take the tiles to ask for, for each image, the most needed first.
    pub fn take_tile_requests(&mut self) -> Vec<(u64, Vec<TileKey>)> {
        std::mem::take(&mut self.tile_requests)
    }

    fn drop_image_tiles(&mut self, plot_id: u64) {
        if let Some(state) = self.tiles.remove(&plot_id) {
            for (id, _) in state.held.values() {
                self.plots.remove(id);
            }
            self.rebuild_plot_order();
            self.revision += 1;
        }
    }

    /// Gives whether a tile plot was shown, hidden or dropped.
    fn update_image_tiles(&mut self, plot_id: u64, image: &TiledImageData, frame: u64) -> bool {
        let pyramid = Pyramid::new(image);
        let mut changed = false;
        if self.tiles.get(&plot_id).is_some_and(|s| s.image != Some((pyramid, image.content))) {
            self.drop_image_tiles(plot_id);
            changed = true;
        }
        let state = self.tiles.entry(plot_id).or_default();
        state.image = Some((pyramid, image.content));
        // A change to the image's plot, such as its place or its colormap, reaches its tiles.
        let parent_entry = &self.plots[&plot_id];
        if state.revision != parent_entry.revision {
            state.revision = parent_entry.revision;
            // The image's plot holds no pixels, so its copy is small.
            let parent = parent_entry.payload.clone();
            for (tile, (id, _)) in &state.held {
                let Some(entry) = self.plots.get(id) else { continue };
                let PrimitiveKind::Mesh(mesh) = &entry.payload.primitive else { continue };
                let ColorSource::Texture2D { width, height, data, .. } = &mesh.colors else { continue };
                let payload = tile_payload(&parent, image, &pyramid, *tile, *width, *height, data.clone());
                let visible = entry.payload.visible;
                self.revision += 1;
                let rev = self.revision;
                let entry = self.plots.get_mut(id).unwrap();
                entry.payload = PlotPayload { id: *id, visible, ..payload };
                entry.revision = rev;
                changed = true;
            }
        }
        let top = pyramid.top_level();
        let whole = TileKey { level: top, column: 0, row: 0 };
        let parent = &self.plots[&plot_id].payload;
        let view = self
            .scenes
            .get(&parent.scene_id)
            .filter(|s| s.state.visible && parent.visible)
            .and_then(|s| visible_part(&s.state, parent, image, self.px_per_unit));

        // The tiles to draw: those held, of the level chosen and coarser, that meet the visible part.
        let mut wanted = vec![whole];
        let mut shown = HashSet::new();
        if let Some((part, level)) = view {
            for l in (level.min(top)..=top).rev() {
                for tile in pyramid.tiles_covering(l, part) {
                    if state.held.contains_key(&tile) {
                        shown.insert(tile);
                    }
                }
            }
            if level < top {
                wanted.extend(pyramid.tiles_covering(level, part));
            }
        }
        // The coarsest tile stays, so the whole image can always be drawn.
        for (tile, (id, used)) in state.held.iter_mut() {
            let show = shown.contains(tile);
            if show || *tile == whole {
                *used = frame;
            }
            if let Some(entry) = self.plots.get_mut(id) {
                if entry.payload.visible != show {
                    entry.payload.visible = show;
                    changed = true;
                }
            }
        }
        let mut asked = Vec::new();
        for tile in wanted {
            if state.pending.len() >= PENDING_TILES {
                break;
            }
            if !state.held.contains_key(&tile) && !state.failed.contains(&tile) && state.pending.insert(tile) {
                asked.push(tile);
            }
        }
        if !asked.is_empty() {
            self.tile_requests.push((plot_id, asked));
        }
        // Drop the tiles unused the longest, beyond those drawn in this frame.
        let state = self.tiles.get_mut(&plot_id).unwrap();
        if state.held.len() > KEPT_TILES + shown.len() {
            let mut old: Vec<(u64, TileKey)> =
                state.held.iter().filter(|(_, (_, used))| *used != frame).map(|(k, (_, used))| (*used, *k)).collect();
            old.sort();
            let excess = state.held.len() - KEPT_TILES - shown.len();
            for (_, tile) in old.into_iter().take(excess) {
                if let Some((id, _)) = state.held.remove(&tile) {
                    self.plots.remove(&id);
                    changed = true;
                }
            }
        }
        changed
    }
}

/// The visible part of `image`, as fractions `[x0, y0, x1, y1]` of its width and height from its
/// top left corner, and the level of the pyramid whose pixels are no larger than the pixels of the
/// screen. `None` when no part of the image is visible.
fn visible_part(
    scene: &wgpu_makie_proto::SceneState,
    plot: &PlotPayload,
    image: &TiledImageData,
    px_per_unit: f32,
) -> Option<([f64; 4], u32)> {
    let m = crate::scene::space_matrices(scene, plot.space, plot.markerspace, false).space_pv
        * Mat4::from_cols_array(&plot.model);
    let [vx, vy, vw, vh] = scene.viewport.map(|v| v as f64);
    // The place on the screen, in pixels from the bottom left corner of the scene, of a point of the plot.
    let screen = |x: f32, y: f32| {
        let c = m * Vec4::new(x, y, 0.0, 1.0);
        let w = if c.w.abs() > 1e-12 { c.w } else { 1.0 };
        [((c.x / w) as f64 + 1.0) / 2.0 * vw, ((c.y / w) as f64 + 1.0) / 2.0 * vh]
    };
    let [xmin, ymin, xmax, ymax] = image.rect;
    let left_top = screen(xmin, ymax);
    let right_bottom = screen(xmax, ymin);
    let (sx, sy) = (right_bottom[0] - left_top[0], left_top[1] - right_bottom[1]);
    if !(sx.abs() > 1e-9 && sy.abs() > 1e-9 && sx.is_finite() && sy.is_finite()) {
        return None;
    }
    // The part of the image inside the scene: 0 to vw across and 0 to vh up.
    let fx = |px: f64| (px - left_top[0]) / sx;
    let fy = |py: f64| (left_top[1] - py) / sy;
    let (x0, x1) = (fx(0.0).min(fx(vw)).max(0.0), fx(0.0).max(fx(vw)).min(1.0));
    let (y0, y1) = (fy(0.0).min(fy(vh)).max(0.0), fy(0.0).max(fy(vh)).min(1.0));
    let _ = (vx, vy);
    if x0 >= x1 || y0 >= y1 {
        return None;
    }
    // Pixels of the screen for each pixel of the full image; a pixel of `level` covers 2^level of them.
    let ppu = px_per_unit.max(0.5) as f64;
    let scale = (sx.abs() / image.size[0].max(1) as f64).max(sy.abs() / image.size[1].max(1) as f64) * ppu;
    let level = if scale >= 1.0 { 0 } else { (-scale.log2()).floor().clamp(0.0, 31.0) as u32 };
    Some(([x0, y0, x1, y1], level))
}

/// The mesh plot that draws `tile`: a rectangle where the tile lies in the image, with the tile
/// as its texture, in the scene, space and order of the image's plot.
fn tile_payload(
    parent: &PlotPayload,
    image: &TiledImageData,
    pyramid: &Pyramid,
    tile: TileKey,
    width: u32,
    height: u32,
    data: TypedBuffer,
) -> PlotPayload {
    let [fx0, fy0, fx1, fy1] = pyramid.tile_fractions(tile);
    let [xmin, ymin, xmax, ymax] = image.rect.map(|v| v as f64);
    let x = |f: f64| (xmin + f * (xmax - xmin)) as f32;
    let y = |f: f64| (ymax - f * (ymax - ymin)) as f32;
    // Top left, top right, bottom right, bottom left; texture row 0 is the top of the tile.
    let positions = [x(fx0), y(fy0), 0.0, x(fx1), y(fy0), 0.0, x(fx1), y(fy1), 0.0, x(fx0), y(fy1), 0.0];
    let uvs = [0.0, 0.0, 1.0, 0.0, 1.0, 1.0, 0.0, 1.0];
    PlotPayload {
        inspectable: false,
        inspector: None,
        primitive: PrimitiveKind::Mesh(MeshData {
            positions: TypedBuffer::from_f32(&positions),
            faces: TypedBuffer::from_u32(&[0, 1, 2, 0, 2, 3]),
            normals: None,
            uvs: Some(TypedBuffer::from_f32(&uvs)),
            colors: ColorSource::Texture2D { width, height, format: image.format, interpolate: image.interpolate, data },
            colormap: image.colormap.clone(),
            uv_transform: [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0],
            shading: false,
            diffuse: [0.0; 3],
            specular: [0.0; 3],
            shininess: 0.0,
            backlight: 0.0,
            interpolate_in_fragment: true,
        }),
        ..parent.clone()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn pyramid(w: u32, h: u32) -> Pyramid {
        Pyramid { size: [w, h], tile_size: 256 }
    }

    #[test]
    fn levels_halve_until_one_tile_holds_the_image() {
        let p = pyramid(100_000, 60_000);
        assert_eq!(p.level_size(0), [100_000, 60_000]);
        assert_eq!(p.level_size(1), [50_000, 30_000]);
        assert_eq!(p.level_size(3), [12_500, 7_500]);
        assert_eq!(p.top_level(), 9);
        assert_eq!(p.level_size(9), [196, 118]);
        assert_eq!(p.tile_counts(0), [391, 235]);
        assert_eq!(pyramid(256, 10).top_level(), 0);
    }

    #[test]
    fn edge_tiles_end_at_the_edge_of_the_image() {
        let p = pyramid(1000, 300);
        // Level 1 is 500 × 150: its second column holds 244 pixels.
        let tile = TileKey { level: 1, column: 1, row: 0 };
        assert_eq!(p.tile_pixels(tile), [256, 0, 500, 150]);
        let f = p.tile_fractions(tile);
        assert!((f[0] - 0.512).abs() < 1e-12 && f[2] == 1.0 && f[3] == 1.0);
    }

    #[test]
    fn covering_tiles_start_at_the_middle_of_the_view() {
        let p = pyramid(1024, 1024);
        let tiles = p.tiles_covering(0, [0.3, 0.3, 0.7, 0.7]);
        assert_eq!(tiles.len(), 4);
        let all = p.tiles_covering(0, [0.0, 0.0, 1.0, 1.0]);
        assert_eq!(all.len(), 16);
        // The four middle tiles come before the corners.
        assert!(all[..4].iter().all(|t| (1..=2).contains(&t.column) && (1..=2).contains(&t.row)));
    }
}

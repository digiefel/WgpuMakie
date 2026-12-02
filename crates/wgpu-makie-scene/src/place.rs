//! Where a dragged block or divider goes. Julia lays out the figure for each place, so this
//! file only reads the place from the pointer. Pixels count from the bottom left of the figure.

use wgpu_makie_proto::{
    BlockPlace, LayoutBlockKind, LayoutBlockMeta, LayoutMeta, LayoutSplitMeta, Side,
};

/// How close to an edge of the figure the pointer chooses that edge.
const FIGURE_EDGE_PX: f64 = 24.0;

/// Near a side of a plot, up to this share of its size, a dragged plot goes to that side. In the
/// middle, the two plots swap. Near the corner where a plot meets the next one, up to the same
/// share, a block goes along all the plots.
const SIDE_SHARE: f64 = 0.25;

pub fn is_plot(block: &LayoutBlockMeta) -> bool {
    matches!(block.kind, LayoutBlockKind::Axis | LayoutBlockKind::Axis3)
}

pub fn contains(bbox: [f32; 4], pos: [f64; 2]) -> bool {
    distance(bbox, pos) == 0.0
}

/// The distance from a point to a box, 0 inside it.
fn distance(bbox: [f32; 4], pos: [f64; 2]) -> f64 {
    let outside = |i: usize| {
        let lo = bbox[i] as f64;
        (lo - pos[i]).max(pos[i] - lo - bbox[i + 2] as f64).max(0.0)
    };
    outside(0).hypot(outside(1))
}

/// The side that `pos` is nearest to, from its distance to each side: its distance inside the box
/// as a share of the box, or the pixels that it lies outside as a negative number.
fn nearest_side(bbox: [f32; 4], pos: [f64; 2]) -> (Side, f64) {
    let depth = |offset: f64, size: f32| if offset < 0.0 { offset } else { offset / (size as f64).max(1.0) };
    let [x, y, w, h] = bbox;
    let (dx, dy) = (pos[0] - x as f64, pos[1] - y as f64);
    [
        (Side::Left, depth(dx, w)),
        (Side::Right, depth(w as f64 - dx, w)),
        (Side::Bottom, depth(dy, h)),
        (Side::Top, depth(h as f64 - dy, h)),
    ]
    .into_iter()
    .min_by(|a, b| a.1.total_cmp(&b.1))
    .unwrap()
}

/// Whether a block on `side` of the plot `target` goes along all the plots instead. It does when that
/// side is an outer side of the plots, and the pointer is near the next plot along it.
fn along_all(plots: &[&LayoutBlockMeta], target: [f32; 4], side: Side, pos: [f64; 2]) -> bool {
    let start = |b: [f32; 4], i: usize| b[i];
    let stop = |b: [f32; 4], i: usize| b[i] + b[i + 2];
    let all_start = |i| plots.iter().map(|p| start(p.bbox_px, i)).fold(f32::MAX, f32::min);
    let all_stop = |i| plots.iter().map(|p| stop(p.bbox_px, i)).fold(f32::MIN, f32::max);
    let (across, along) = if matches!(side, Side::Left | Side::Right) { (0, 1) } else { (1, 0) };
    let is_outer = match side {
        Side::Left | Side::Bottom => start(target, across) < all_start(across) + 2.0,
        Side::Right | Side::Top => stop(target, across) > all_stop(across) - 2.0,
    };
    let share = (pos[along] - start(target, along) as f64) / (target[along + 2] as f64).max(1.0);
    let meets_before = start(target, along) > all_start(along) + 2.0;
    let meets_after = stop(target, along) < all_stop(along) - 2.0;
    is_outer && ((meets_before && share < SIDE_SHARE) || (meets_after && share > 1.0 - SIDE_SHARE))
}

/// The place where `block` goes when it is dropped with the pointer at `pos` and its box at
/// `floating`, or `None` where a drop changes nothing.
pub fn block_place(
    layout: &LayoutMeta,
    block: &LayoutBlockMeta,
    pos: [f64; 2],
    floating: [f32; 4],
) -> Option<BlockPlace> {
    place_and_owner(layout, block, pos, floating).0
}

/// A map of the places where `block` can be dropped, which a drag draws so that each place shows
/// before the pointer reaches it. It samples the place of a drop at the center of each square of
/// `step_px` pixels, and finds the exact borders between places.
#[derive(Debug, Clone)]
pub struct DropZones {
    /// A number for this map, different for every map.
    pub id: u64,
    pub step_px: f32,
    pub cols: usize,
    pub rows: usize,
    /// The places where the block can go, each once. `BlockPlace::Inside` has an empty box, so that
    /// one plot is one zone.
    pub places: Vec<BlockPlace>,
    /// The zone at the center of each square, row by row from the bottom left of the figure.
    pub cells: Vec<DropZone>,
    /// The borders between zones, as segments in pixels of the figure.
    pub borders: Vec<Border>,
}

/// A zone of `DropZones`.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DropZone {
    /// The place of a drop, as an index in `DropZones::places`, or `None` where a drop changes
    /// nothing.
    pub place: Option<usize>,
    /// The block that the place is next to, inside, or in the place of.
    pub owner: Option<u64>,
}

/// A segment of the border between two zones.
#[derive(Debug, Clone, Copy)]
pub struct Border {
    pub ends: [[f32; 2]; 2],
    pub zones: [DropZone; 2],
}

impl DropZones {
    /// The zone under `pos`, in pixels of the figure.
    pub fn at(&self, pos: [f64; 2]) -> Option<&DropZone> {
        let (col, row) = ((pos[0] / self.step_px as f64).floor(), (pos[1] / self.step_px as f64).floor());
        let inside = col >= 0.0 && row >= 0.0 && (col as usize) < self.cols && (row as usize) < self.rows;
        inside.then(|| &self.cells[row as usize * self.cols + col as usize])
    }
}

/// The drop zones of `block` in `layout`.
pub fn drop_zones(layout: &LayoutMeta, block: &LayoutBlockMeta, step_px: f32) -> DropZones {
    static NEXT_ID: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
    let [width, height] = layout.figure_size;
    let (cols, rows) = ((width / step_px).ceil() as usize, (height / step_px).ceil() as usize);
    // The place of a drop at `pos`, with an empty box for `Inside`.
    let place_at = |pos: [f64; 2]| {
        let floating = [pos[0] as f32, pos[1] as f32, block.bbox_px[2], block.bbox_px[3]];
        let (mut place, owner) = place_and_owner(layout, block, pos, floating);
        if let Some(BlockPlace::Inside { bbox_px, .. }) = &mut place {
            *bbox_px = [0.0; 4];
        }
        (place, owner)
    };
    let center = |col: usize, row: usize| [(col as f64 + 0.5) * step_px as f64, (row as f64 + 0.5) * step_px as f64];

    let mut places: Vec<BlockPlace> = Vec::new();
    let mut cells = Vec::with_capacity(cols * rows);
    for row in 0..rows {
        for col in 0..cols {
            let (place, owner) = place_at(center(col, row));
            let place = place.map(|place| match places.iter().position(|p| *p == place) {
                Some(i) => i,
                None => {
                    places.push(place);
                    places.len() - 1
                }
            });
            cells.push(DropZone { place, owner });
        }
    }

    // Marching squares: in each square between four centers that are not all in one zone, find
    // where each side of the square crosses a border, and join those points.
    let mut borders = Vec::new();
    for row in 0..rows.saturating_sub(1) {
        for col in 0..cols.saturating_sub(1) {
            let corners = [(col, row), (col + 1, row), (col + 1, row + 1), (col, row + 1)];
            let zone = |(c, r): (usize, usize)| cells[r * cols + c];
            if corners.iter().all(|&c| zone(c) == zone(corners[0])) {
                continue;
            }
            let mut crossings: Vec<([f32; 2], [DropZone; 2])> = Vec::new();
            for i in 0..4 {
                let (a, b) = (corners[i], corners[(i + 1) % 4]);
                if zone(a) == zone(b) {
                    continue;
                }
                // Halve the side until the crossing is known to a hundredth of a pixel.
                let (mut lo, mut hi) = (center(a.0, a.1), center(b.0, b.1));
                let first = place_at(lo);
                for _ in 0..8 {
                    let mid = [0.5 * (lo[0] + hi[0]), 0.5 * (lo[1] + hi[1])];
                    if place_at(mid) == first { lo = mid } else { hi = mid }
                }
                let point = [(0.5 * (lo[0] + hi[0])) as f32, (0.5 * (lo[1] + hi[1])) as f32];
                crossings.push((point, [zone(a), zone(b)]));
            }
            if let [(p, zones), (q, _)] = crossings[..] {
                borders.push(Border { ends: [p, q], zones });
            } else {
                // Three or four zones meet in the square: join each crossing to their middle.
                let n = crossings.len() as f32;
                let mid = [
                    crossings.iter().map(|c| c.0[0]).sum::<f32>() / n,
                    crossings.iter().map(|c| c.0[1]).sum::<f32>() / n,
                ];
                borders.extend(crossings.iter().map(|&(p, zones)| Border { ends: [p, mid], zones }));
            }
        }
    }
    let id = NEXT_ID.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    DropZones { id, step_px, cols, rows, places, cells, borders }
}

/// The place of a drop, as in `block_place`, and the block that the place belongs to.
fn place_and_owner(
    layout: &LayoutMeta,
    block: &LayoutBlockMeta,
    pos: [f64; 2],
    floating: [f32; 4],
) -> (Option<BlockPlace>, Option<u64>) {
    // A plot with the same box as the block shares its cell, such as a second y-axis, and moves along.
    let plots: Vec<&LayoutBlockMeta> = layout
        .blocks
        .iter()
        .filter(|b| is_plot(b) && b.block_id != block.block_id && b.bbox_px != block.bbox_px)
        .collect();
    let nearest = |blocks: &[&LayoutBlockMeta]| -> Option<LayoutBlockMeta> {
        let by_distance = |a: &&&LayoutBlockMeta, b: &&&LayoutBlockMeta| {
            distance(a.bbox_px, pos).total_cmp(&distance(b.bbox_px, pos))
        };
        blocks.iter().min_by(by_distance).map(|b| (**b).clone())
    };

    let inside = |plot: LayoutBlockMeta| {
        (Some(BlockPlace::Inside { target_id: plot.block_id, bbox_px: floating }), Some(plot.block_id))
    };
    if block.kind == LayoutBlockKind::Inset {
        return nearest(&plots).map_or((None, None), inside);
    }
    if block.kind == LayoutBlockKind::Legend || block.parent_id.is_some() {
        if let Some(plot) = nearest(&plots).filter(|p| contains(p.bbox_px, pos)) {
            return inside(plot);
        }
    }

    let [width, height] = layout.figure_size;
    let edges = [
        (Side::Left, pos[0]),
        (Side::Right, width as f64 - pos[0]),
        (Side::Bottom, pos[1]),
        (Side::Top, height as f64 - pos[1]),
    ];
    let (edge, edge_distance) = edges.into_iter().min_by(|a, b| a.1.total_cmp(&b.1)).unwrap();
    if edge_distance < FIGURE_EDGE_PX {
        return (Some(BlockPlace::Edge { side: edge }), None);
    }
    if block.parent_id.is_none() && contains(block.bbox_px, pos) {
        return (None, None);
    }

    // A plot goes beside plots. Any other block also goes beside blocks that stand outside the plots.
    let mut targets = plots.clone();
    if !is_plot(block) {
        targets.extend(layout.blocks.iter().filter(|b| {
            !is_plot(b) && b.movable && b.parent_id.is_none() && b.block_id != block.block_id
        }));
    }
    let Some(target) = nearest(&targets) else { return (None, None) };
    let owner = Some(target.block_id);
    let (mut side, depth) = nearest_side(target.bbox_px, pos);
    if !is_plot(&target) {
        // A block stands beside a vertical block, and above or below a horizontal one.
        let [x, y, w, h] = target.bbox_px;
        side = match target.is_vertical {
            true if pos[0] < (x + w / 2.0) as f64 => Side::Left,
            true => Side::Right,
            false if pos[1] < (y + h / 2.0) as f64 => Side::Bottom,
            false => Side::Top,
        };
    } else if is_plot(block) && depth > SIDE_SHARE {
        return (Some(BlockPlace::Swap { target_id: target.block_id }), owner);
    } else if along_all(&plots, target.bbox_px, side, pos) {
        return (Some(BlockPlace::BesideAll { side }), owner);
    }
    (Some(BlockPlace::Beside { target_id: target.block_id, side }), owner)
}

/// The share of the first column or row when the divider is dropped at `pos`, and where the divider
/// then lies.
pub fn split_share(split: &LayoutSplitMeta, pos: f64) -> (f32, f32) {
    // Rows count from the top, so their pixels decrease.
    let direction = (split.stop_px - split.start_px).signum();
    let total = ((split.stop_px - split.start_px).abs() - split.gap_px).max(1.0);
    let share = ((pos as f32 - split.start_px) * direction - split.gap_px / 2.0) / total;
    let share = share.clamp(0.05, 0.95);
    (share, split.start_px + direction * (share * total + split.gap_px / 2.0))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn block(block_id: u64, kind: LayoutBlockKind, bbox_px: [f32; 4]) -> LayoutBlockMeta {
        LayoutBlockMeta {
            block_id,
            kind,
            bbox_px,
            parent_id: None,
            scene_id: None,
            is_vertical: kind == LayoutBlockKind::Legend,
            movable: true,
        }
    }

    #[test]
    fn a_block_can_reach_every_place() {
        // Two plots, a legend at their right and a colorbar below them.
        let layout = LayoutMeta {
            figure_size: [1000.0, 600.0],
            blocks: vec![
                block(1, LayoutBlockKind::Axis, [50.0, 150.0, 350.0, 400.0]),
                block(2, LayoutBlockKind::Axis, [450.0, 150.0, 350.0, 400.0]),
                block(3, LayoutBlockKind::Legend, [840.0, 310.0, 100.0, 80.0]),
                block(4, LayoutBlockKind::Colorbar, [50.0, 60.0, 750.0, 16.0]),
            ],
            splits: vec![],
        };
        let place = |id: usize, pos: [f64; 2]| {
            let size = layout.blocks[id - 1].bbox_px;
            let floating = [pos[0] as f32, pos[1] as f32, size[2], size[3]];
            block_place(&layout, &layout.blocks[id - 1], pos, floating)
        };

        // The legend goes inside either plot, beside one plot, or along the whole figure.
        assert!(matches!(place(3, [200.0, 300.0]), Some(BlockPlace::Inside { target_id: 1, .. })));
        assert!(matches!(place(3, [600.0, 300.0]), Some(BlockPlace::Inside { target_id: 2, .. })));
        assert_eq!(place(3, [820.0, 500.0]), Some(BlockPlace::Beside { target_id: 2, side: Side::Right }));
        assert_eq!(place(3, [990.0, 300.0]), Some(BlockPlace::Edge { side: Side::Right }));
        assert_eq!(place(3, [880.0, 350.0]), None);

        // The colorbar goes below one plot, or below both when the pointer is between them.
        assert_eq!(place(4, [200.0, 120.0]), Some(BlockPlace::Beside { target_id: 1, side: Side::Bottom }));
        assert_eq!(place(4, [425.0, 120.0]), Some(BlockPlace::BesideAll { side: Side::Bottom }));
        assert_eq!(place(4, [870.0, 320.0]), Some(BlockPlace::Beside { target_id: 3, side: Side::Left }));

        // A plot swaps with another plot, or goes to one of its sides.
        assert_eq!(place(1, [625.0, 350.0]), Some(BlockPlace::Swap { target_id: 2 }));
        assert_eq!(place(1, [625.0, 530.0]), Some(BlockPlace::Beside { target_id: 2, side: Side::Top }));
        assert_eq!(place(1, [200.0, 300.0]), None);
    }

    #[test]
    fn a_divider_follows_the_pointer() {
        let mut split = LayoutSplitMeta {
            grid_id: 1,
            is_vertical: true,
            index: 1,
            start_px: 100.0,
            pos_px: 300.0,
            stop_px: 500.0,
            gap_px: 20.0,
            span_min_px: 0.0,
            span_max_px: 100.0,
        };
        assert_eq!(split_share(&split, 300.0), (0.5, 300.0));
        let (share, pos) = split_share(&split, 205.0);
        assert!((share - 0.25).abs() < 1e-6 && (pos - 205.0).abs() < 1e-3);
        // A divider between two rows: the first row is the upper one.
        (split.is_vertical, split.start_px, split.stop_px) = (false, 500.0, 100.0);
        assert!((split_share(&split, 395.0).0 - 0.25).abs() < 1e-6);
    }
}

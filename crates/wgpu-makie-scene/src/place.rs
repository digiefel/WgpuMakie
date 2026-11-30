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

    let inside = |plot: LayoutBlockMeta| BlockPlace::Inside { target_id: plot.block_id, bbox_px: floating };
    if block.kind == LayoutBlockKind::Inset {
        return nearest(&plots).map(inside);
    }
    if block.kind == LayoutBlockKind::Legend || block.parent_id.is_some() {
        if let Some(plot) = nearest(&plots).filter(|p| contains(p.bbox_px, pos)) {
            return Some(inside(plot));
        }
    }

    let [width, height] = layout.figure_size;
    let edges = [
        (Side::Left, pos[0]),
        (Side::Right, width as f64 - pos[0]),
        (Side::Bottom, pos[1]),
        (Side::Top, height as f64 - pos[1]),
    ];
    let (edge, edge_distance) = edges.into_iter().min_by(|a, b| a.1.total_cmp(&b.1))?;
    if edge_distance < FIGURE_EDGE_PX {
        return Some(BlockPlace::Edge { side: edge });
    }
    if block.parent_id.is_none() && contains(block.bbox_px, pos) {
        return None;
    }

    // A plot goes beside plots. Any other block also goes beside blocks that stand outside the plots.
    let mut targets = plots.clone();
    if !is_plot(block) {
        targets.extend(layout.blocks.iter().filter(|b| {
            !is_plot(b) && b.movable && b.parent_id.is_none() && b.block_id != block.block_id
        }));
    }
    let target = nearest(&targets)?;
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
        return Some(BlockPlace::Swap { target_id: target.block_id });
    } else if along_all(&plots, target.bbox_px, side, pos) {
        return Some(BlockPlace::BesideAll { side });
    }
    Some(BlockPlace::Beside { target_id: target.block_id, side })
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

//! Choose the points to draw for large lines and scatter plots.

use glam::Mat4;

/// How far, in pixels of the screen, the drawn line can be from the line through all the points.
const TOLERANCE: f32 = 0.5;
/// The points in each of the smallest blocks, and the blocks that each larger block joins.
const LEAF: usize = 16;
const FANOUT: usize = 4;
/// Points up to this many pixels outside the view are drawn as if inside, so that thick lines show.
const MARGIN: f32 = 256.0;

/// The part of the data in view, and its scale, for a view that keeps the x and y directions.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LineView {
    min: [f32; 2],
    max: [f32; 2],
    /// Pixels per data unit.
    scale: [f32; 2],
}

impl LineView {
    /// `to_clip` takes the points to clip space, and `size` is the size of the view in pixels.
    /// `None` for a view that turns the data, as in 3D.
    // TODO: views that turn the data. They draw every point.
    pub fn new(to_clip: &Mat4, size: [f32; 2]) -> Option<Self> {
        let m = to_clip.to_cols_array_2d();
        let turned = m[1][0] != 0.0 || m[2][0] != 0.0 || m[0][1] != 0.0 || m[2][1] != 0.0;
        let perspective = m[0][3] != 0.0 || m[1][3] != 0.0 || m[2][3] != 0.0 || m[3][3] != 1.0;
        if turned || perspective || m[0][0] == 0.0 || m[1][1] == 0.0 {
            return None;
        }
        let mut view = Self { min: [0.0; 2], max: [0.0; 2], scale: [0.0; 2] };
        for k in 0..2 {
            let edge = 1.0 + 2.0 * MARGIN / size[k];
            let (a, b) = ((-edge - m[3][k]) / m[k][k], (edge - m[3][k]) / m[k][k]);
            view.min[k] = a.min(b);
            view.max[k] = a.max(b);
            view.scale[k] = 0.5 * size[k] * m[k][k].abs();
        }
        Some(view)
    }
}

/// A block of consecutive points.
#[derive(Debug, Clone, Copy)]
struct Block {
    /// The smallest box around its points, without those that break the line.
    min: [f32; 2],
    max: [f32; 2],
    /// For x and for y, the indices of the points at `min` and at `max`.
    ends: [[u32; 2]; 2],
    /// Whether a point in it breaks the line.
    gap: bool,
}

impl Block {
    const EMPTY: Block = Block { min: [f32::INFINITY; 2], max: [f32::NEG_INFINITY; 2], ends: [[0; 2]; 2], gap: false };

    fn join(mut self, other: &Block) -> Block {
        for k in 0..2 {
            if other.min[k] < self.min[k] {
                self.min[k] = other.min[k];
                self.ends[k][0] = other.ends[k][0];
            }
            if other.max[k] > self.max[k] {
                self.max[k] = other.max[k];
                self.ends[k][1] = other.ends[k][1];
            }
        }
        self.gap |= other.gap;
        self
    }
}

/// The blocks of a line, from which [`LineLod::select`] chooses the points to draw.
///
/// A block that is narrower than `TOLERANCE` on the screen, in x or in y, is drawn with four
/// points: its first and last, and its two ends in the other direction. The line through the block
/// covers everything between these ends, so the four points show the same line. Any other block is
/// split into smaller ones, and the smallest are drawn with all their points. The rule is the same
/// for any number of points in any order. The renderer decides which styles of line can use it.
#[derive(Debug, Clone)]
pub struct LineLod {
    count: usize,
    /// The blocks of `LEAF` points, then the larger blocks that join `FANOUT` of those before.
    levels: Vec<Vec<Block>>,
}

impl LineLod {
    /// `points` holds the x, y and z of each point.
    pub fn build(points: &[f32]) -> Self {
        let leaves = points.chunks(LEAF * 3).enumerate().map(|(i, chunk)| {
            let mut block = Block::EMPTY;
            for (j, p) in chunk.chunks_exact(3).enumerate() {
                // The shader breaks the line at the same points.
                if p.iter().all(|v| v.abs() < 1e30) {
                    let (at, index) = ([p[0], p[1]], (i * LEAF + j) as u32);
                    block = block.join(&Block { min: at, max: at, ends: [[index; 2]; 2], gap: false });
                } else {
                    block.gap = true;
                }
            }
            block
        });
        let mut levels = vec![leaves.collect::<Vec<_>>()];
        while levels[levels.len() - 1].len() > 1 {
            let joined = levels[levels.len() - 1].chunks(FANOUT);
            let joined = joined.map(|blocks| blocks.iter().fold(Block::EMPTY, Block::join)).collect();
            levels.push(joined);
        }
        Self { count: points.len() / 3, levels }
    }

    /// The indices of the points to draw in `view`, in order.
    pub fn select(&self, view: &LineView) -> Vec<u32> {
        let mut out = Vec::new();
        if self.count > 0 {
            self.select_block(self.levels.len() - 1, 0, view, &mut out);
        }
        // One point can be several of the four of its block.
        out.dedup();
        out
    }

    fn select_block(&self, level: usize, i: usize, view: &LineView, out: &mut Vec<u32>) {
        let block = &self.levels[level][i];
        let size = LEAF * FANOUT.pow(level as u32);
        let (first, end) = (i * size, ((i + 1) * size).min(self.count));
        let outside = (0..2).any(|k| block.min[k] > view.max[k] || block.max[k] < view.min[k]);
        let narrow = (0..2).find(|&k| (block.max[k] - block.min[k]) * view.scale[k] < TOLERANCE);
        let (first_point, last_point) = (first as u32, end as u32 - 1);
        match narrow {
            // A line between two points of the block stays in its box, which is out of view.
            _ if outside => out.extend([first_point, last_point]),
            Some(k) if !block.gap => {
                let [a, b] = block.ends[1 - k];
                out.extend([first_point, a.min(b), a.max(b), last_point]);
            }
            _ if level == 0 => out.extend(first_point..=last_point),
            _ => {
                for child in i * FANOUT..((i + 1) * FANOUT).min(self.levels[level - 1].len()) {
                    self.select_block(level - 1, child, view, out);
                }
            }
        }
    }
}

/// Deterministic strided LOD for massive (>100k) scatter clouds.
#[derive(Debug, Clone)]
pub struct ScatterLod {
    pub raw_point_count: usize,
    pub levels: Vec<(usize, Vec<u32>)>,
}

const SCATTER_LOD_THRESHOLD: usize = 100_000;

impl ScatterLod {
    pub fn build(raw_positions: &[f32]) -> Self {
        let count = raw_positions.len() / 3;
        if count <= SCATTER_LOD_THRESHOLD {
            return Self {
                raw_point_count: count,
                levels: Vec::new(),
            };
        }
        let mut levels = Vec::new();
        let mut stride = 4usize;
        while count / stride >= 25_000 {
            let indices: Vec<u32> = (0..count).step_by(stride).map(|i| i as u32).collect();
            levels.push((stride, indices));
            stride *= 4;
        }
        Self {
            raw_point_count: count,
            levels,
        }
    }

    /// Select stride indices when zoomed out, or `None` to draw all points.
    pub fn select_indices(&self, zoomed_in_fraction: f64) -> Option<&[u32]> {
        if self.levels.is_empty() {
            return None;
        }
        let estimated_visible = (self.raw_point_count as f64) * zoomed_in_fraction.clamp(0.001, 1.0);
        if estimated_visible <= 200_000.0 {
            return None;
        }
        for (stride, indices) in &self.levels {
            if estimated_visible / (*stride as f64) <= 200_000.0 {
                return Some(indices);
            }
        }
        self.levels.last().map(|(_, idx)| idx.as_slice())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SIZE: [f32; 2] = [1600.0, 1000.0];

    fn view(x: [f32; 2], y: [f32; 2]) -> LineView {
        LineView::new(&Mat4::orthographic_rh_gl(x[0], x[1], y[0], y[1], -10.0, 10.0), SIZE).unwrap()
    }

    // The distance in pixels from `p` to the line from `a` to `b`.
    fn distance(p: [f32; 2], a: [f32; 2], b: [f32; 2]) -> f32 {
        let (d, q) = ([b[0] - a[0], b[1] - a[1]], [p[0] - a[0], p[1] - a[1]]);
        let length = d[0] * d[0] + d[1] * d[1];
        let t = if length > 0.0 { ((q[0] * d[0] + q[1] * d[1]) / length).clamp(0.0, 1.0) } else { 0.0 };
        (q[0] - t * d[0]).hypot(q[1] - t * d[1])
    }

    // Lines from 0 to 1 in x and y, each with one point far from the others and a gap.
    fn line(kind: &str, n: usize) -> Vec<f32> {
        let mut points: Vec<f32> = (0..n)
            .flat_map(|i| {
                let t = i as f32 / n as f32;
                let noise = ((i as u32).wrapping_mul(2654435761) >> 16) as f32 / 65536.0;
                match kind {
                    "wave" => [t, 0.5 + 0.3 * (40.0 * t).sin(), 0.0],
                    "noise" => [t, 0.2 + 0.4 * noise, 0.0],
                    "noise in x" => [0.2 + 0.4 * noise, t, 0.0],
                    _ => [0.5 + 0.4 * t * (60.0 * t).cos(), 0.5 + 0.4 * t * (60.0 * t).sin(), 0.0],
                }
            })
            .collect();
        points[(n / 2) * 3 + 1] = 0.99;
        points[(n / 3) * 3 + 1] = f32::NAN;
        points
    }

    #[test]
    fn the_drawn_line_is_within_the_tolerance_for_any_number_of_points() {
        for kind in ["wave", "noise", "noise in x", "spiral"] {
            for n in [10, 15, 16, 17, 64, 65, 1_000, 16_384, 16_385, 65_536, 65_537, 300_000] {
                let points = line(kind, n);
                let lod = LineLod::build(&points);
                for (x, y) in [([0.0, 1.0], [0.0, 1.0]), ([0.4, 0.6], [0.3, 0.9]), ([0.5, 0.501], [0.5, 0.501])] {
                    let view = view(x, y);
                    let drawn = lod.select(&view);
                    assert!(drawn.windows(2).all(|w| w[0] < w[1]), "{kind}, {n} points: not in order");
                    assert!(drawn.contains(&((n / 3) as u32)) || x[1] < 1.0, "{kind}, {n} points: no gap");
                    let pixel = |i: u32| [points[i as usize * 3] * view.scale[0], points[i as usize * 3 + 1] * view.scale[1]];
                    let mut next = 0;
                    for i in 0..n {
                        while next < drawn.len() - 1 && (drawn[next] as usize) < i {
                            next += 1;
                        }
                        let p = [points[i * 3], points[i * 3 + 1]];
                        if !(0..2).all(|k| p[k] >= [x, y][k][0] && p[k] <= [x, y][k][1]) {
                            continue;
                        }
                        // The line that covers a point can be up to three points away in its block.
                        let near = drawn[next.saturating_sub(3)..(next + 3).min(drawn.len())].windows(2);
                        let off = near.map(|w| distance(pixel(i as u32), pixel(w[0]), pixel(w[1]))).fold(f32::INFINITY, f32::min);
                        let alone = drawn.binary_search(&(i as u32)).is_ok();
                        assert!(alone || off <= TOLERANCE + 0.01, "{kind}, {n} points, x from {x:?}: point {i} is {off} pixels away");
                    }
                }
            }
        }
    }

    #[test]
    fn a_large_line_draws_few_points() {
        for kind in ["wave", "noise", "noise in x", "spiral"] {
            let lod = LineLod::build(&line(kind, 1_000_000));
            let drawn = lod.select(&view([0.0, 1.0], [0.0, 1.0])).len();
            assert!(drawn < 60_000, "{kind}: {drawn} points");
        }
    }
}

// Draw the markers `FastPixel()` without triangles. A graphics card needs four corners and two triangles for a square marker, which takes most of
// the time if it covers only a few pixels. Here a computation finds the pixels of each marker and writes the nearest marker into each one:
//
//     FIRST             each marker writes its depth, and the nearest one stays         depths:   .  0.4  0.4   .   0.7
//     FIRST, SECOND     the marker that has the depth of a pixel writes its number      markers:  .   3    3    .    8
//
// Then one rectangle over the whole scene gives each pixel the color and the depth of its marker. So the plot hides other plots, and they hide
// it, as if the markers had been drawn one by one. To find what the user points at, the same rectangle gives each pixel the number of its marker.
//
// Almost all of the time goes into writing to places all over the memory. So if a plot has many markers of the same size, each one writes only its
// first pixel, the one at the top left (`ONE_PIXEL`). For markers of 2 x 2 pixels, the rectangle then takes the nearest of the four markers
// that begin at a pixel, left of it, above it, or both:
//
//     written:   3  .  .        shown:   3  3  .
//                .  8  .                 3  8  8        8 is nearer than 3
//                .  .  .                 .  8  8
//
// For larger markers, two more computations find the nearest one (`SPREADS`), first along each row (`THIRD`) and then along each column
// (`THIRD`, `DOWN`):
//
//     written:   3  .  .  .  .        rows:   3  3  3  .  .        columns:   3  3  3  .  .
//                .  8  .  .  .                .  8  8  8  .                   3  8  8  8  .
//                .  .  .  .  .                .  .  .  .  .                   3  8  8  8  .
//                .  .  .  .  .                .  .  .  .  .                   .  8  8  8  .
//
// `pixels` starts as zeros, which stand for a pixel without a marker. It has the depth of each pixel, row by row, and then the number of its
// marker plus 1. The bits of the depths are inverted, so that the nearest marker has the largest number. `MARGIN` more columns at the left and
// rows at the top are for the markers that begin outside of the scene, and some at the right and at the bottom fill the last tiles. With `SPREADS`, the results of the two computations follow, a byte for each
// pixel: how many pixels to the left and above the nearest marker begins. With `SOME_LARGE`, the markers that cover too many pixels get a bit in `bits`, and are drawn as
// rectangles: see `lists.wgsl`.
//
// All plots of a scene that write their pixels in the same way share `pixels`: first all of them write their depths, then all write their numbers. In each pixel,
// the nearest marker of all these plots stays, and each plot then shows only its own markers. So ten plots need no more memory than one.

// The longest side of a marker, as in `large.jl`, and of one that writes all of its pixels.
const LONGEST_SIDE = 16u;
const MOST_PIXELS = 4f;
const MARGIN = LONGEST_SIDE;
// The plots of a scene can share `pixels`. Then the markers of this plot come after those of the plots before it.
fn markers_before() -> u32 { return 65536u * u32(plot.before.x) + u32(plot.before.y); }
fn grid_size() -> vec2u { return TILE * tile_grid(); }
fn pixel_count() -> u32 { return grid_size().x * grid_size().y; }
//#if SHAPED
// The numbers of 4 x 4 places that lie together on the screen also lie together in the memory, because a marker touches places in several rows.
fn by_blocks(place: vec2u, width: u32) -> u32 { return 16 * ((place.y / 4) * (width / 4) + place.x / 4) + 4 * (place.y % 4) + place.x % 4; }
//#end
fn index_of(pixel: vec2i) -> u32 {
  let place = vec2u(pixel + i32(MARGIN));
  //#if SHAPED
  return by_blocks(place, grid_size().x);
  //#else
  return place.y * grid_size().x + place.x;
  //#end
}

// ## Tiles
//
// Few markers touch only a small part of the scene. So the scene is divided into tiles of 16 x 16 pixels, each with a number in `pixels` after all else: 1 if a
// marker covers a part of it. Then comes a list of these tiles, and then how many it has, with two ones, which is how the graphics card is told to compute for each tile
// of the list. All other tiles are left out, because their pixels are zero.
const TILE = 16u;
fn tile_grid() -> vec2u { return (vec2u(scene.size) + MARGIN + TILE - 1) / TILE; }
fn tile_count() -> u32 { return tile_grid().x * tile_grid().y; }
fn number_of(tile: vec2u) -> u32 {
  //#if SPREADS
  return 2 * pixel_count() + pixel_count() / 4 + tile.y * tile_grid().x + tile.x;
  //#else
  return 2 * pixel_count() + tile.y * tile_grid().x + tile.x;
  //#end
}

// How many pixels a marker of this size covers: always the same number, wherever it lies between them, and at least one.
fn sides_of(size: vec2f, w: f32) -> vec2f {
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  return whole_sides(0.5 * abs(plot.scale.xy * size) * scene.size * abs(vec2f(markerspace[0].x, markerspace[1].y)) / w);
}

//#if SHAPED
// ## Markers with a shape
//
// TRIAL: in a plane, the layer of a marker says both which marker it is and how near it is, so one number for each pixel is enough.
fn first_layer() -> u32 { return 65536u * u32(plot.layers.x) + u32(plot.layers.y); }
const BLOCK = 4;
fn bound_of(block: vec2i) -> u32 { return (u32(block.y) + MARGIN / 4) * (grid_size().x / 4) + u32(block.x) + MARGIN / 4; }
fn radii_of() -> vec2f {
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  return 0.25 * plot.filled * abs(plot.scale.xy * plot.size) * scene.size * abs(vec2f(markerspace[0].x, markerspace[1].y)) / markerspace[3].w;
}
fn is_inside(p: vec2f, radii: vec2f) -> bool {
  if (plot.shape == 1) { return all(p >= -radii) && all(p < radii); }
  let away = p / radii;
  return dot(away, away) < 1;
}
fn center_at(piece: u32) -> vec2f {
  let clip = to_clip(position_at(piece));
  let from = scene.from_clip[u32(plot.markerspace)];
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  return to_screen(clip / dot(vec4f(from[0].w, from[1].w, from[2].w, from[3].w), clip) + markerspace * vec4f(plot.scale * plot.marker_offset, 0));
}
//#end

//#if SHAPED
//#if SOME_LARGE
// ## Drawing only the markers that can be seen
//
// TRIAL: the scene is divided into cells of 2, 4 or 8 pixels, the largest of which every marker covers one whole wherever it lies.
//
//     FIRST, DOWN       each marker writes its layer into the pixel of its center, and the newest stays: only these markers go on
//     FIRST             each marker raises the layer of the cells that it covers whole
//     THIRD             each tile of some cells gets the lowest layer of them
//     FIRST, SECOND     a marker that touches a cell with a lower layer than its own gets a bit in `bits`, and is drawn with triangles
//
// The cells begin `pixels`, the tiles come after half as many numbers as there are pixels, and the second half has the pixels of the centers. Of two markers
// with their centers in one pixel, the older one shows less than a pixel at its edge.
fn cell_side() -> i32 {
  let radii = radii_of();
  let radius = min(radii.x, radii.y);
  // A cell of n x n pixels is covered whole if the centers of its pixels are, which lie at most (n - 0.5) * sqrt(2) from the center of the marker.
  return select(select(select(1, 2, radius >= 2.13), 4, radius >= 4.96), 8, radius >= 10.61);
}
fn tile_side() -> i32 { return min(4 * cell_side(), 16); }
fn index_in(place: vec2u, side: i32) -> u32 {
  let width = grid_size().x / u32(side);
  if (side == 8) { return place.y * width + place.x; }
  return by_blocks(place, width);
}
fn cell_index(cell: vec2i, side: i32) -> u32 { return index_in(vec2u(cell + i32(MARGIN) / side), side); }
fn index_of_tile(tile: vec2i, side: i32) -> u32 { let place = vec2u(tile + i32(MARGIN) / side); return tiles_start() + place.y * (grid_size().x / u32(side)) + place.x; }
// Cells of one pixel take the first half whole. They need no pixels of the centers, which would say the same.
fn tiles_start() -> u32 { return select(pixel_count() / 2, pixel_count(), cell_side() == 1); }
fn is_in_scene(place: vec2f) -> bool { return all(place >= vec2f(0)) && all(place < scene.size); }
//#end
//#end

//#if FIRST
//#if SHAPED
struct Box { middle: vec2f, low: vec2i, high: vec2i }
fn box_of(piece: u32, radii: vec2f) -> Box {
  let middle = center_at(piece);
  if (!is_point(position_at(piece))) { return Box(middle, vec2i(1), vec2i(0)); }
  let from_side = round(256 * (middle - radii)) / 256;
  let to_side = round(256 * (middle + radii)) / 256;
  return Box(middle, max(vec2i(ceil(from_side - 0.5)), vec2i(0)), min(vec2i(ceil(to_side - 0.5)) - 1, vec2i(scene.size) - 1));
}
fn start_tiles(box: Box) {
  let end = vec2u(box.high + i32(MARGIN)) / TILE;
  for (var tile = vec2u(box.low + i32(MARGIN)) / TILE; tile.y <= end.y; tile.y++) {
    for (var x = tile.x; x <= end.x; x++) {
      let i = number_of(vec2u(x, tile.y));
      if (atomicLoad(&pixels[i]) == 0 && atomicExchange(&pixels[i], 1) == 0) {
        let tiles = number_of(vec2u(0)) + tile_count();
        atomicStore(&pixels[tiles + atomicAdd(&pixels[tiles + tile_count()], 1)], tile.y * tile_grid().x + x);
      }
    }
  }
}
//#if SOME_LARGE
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let k = 64 * (65535 * group.y + group.x) + local;
  if (k >= position_count()) { return; }
  let piece = position_count() - 1 - k;
  let own = first_layer() + piece + 1;
  let radii = radii_of();
  let box = box_of(piece, radii);
  if (any(box.low > box.high) || shows_nothing(color_at(piece))) { return; }
  let center = pixel_count() + index_of(vec2i(floor(box.middle)));
  //#if DOWN
  start_tiles(box);
  if (cell_side() > 1 && is_in_scene(box.middle) && atomicLoad(&pixels[center]) < own) { atomicMax(&pixels[center], own); }
  //#else
  if (cell_side() > 1 && is_in_scene(box.middle) && atomicLoad(&pixels[center]) > own) { return; }
  let side = cell_side();
  //#if SECOND
  // The tiles say at once that most hidden markers are hidden.
  let wide = tile_side();
  var is_hidden = true;
  for (var y = box.low.y / wide; y <= box.high.y / wide && is_hidden; y++) {
    for (var x = box.low.x / wide; x <= box.high.x / wide; x++) {
      if (atomicLoad(&pixels[index_of_tile(vec2i(x, y), wide)]) <= own) { is_hidden = false; break; }
    }
  }
  if (is_hidden) { return; }
  // Only the cells in the circle count, each by its pixel nearest to the center.
  let low = box.low / side;
  let high = box.high / side;
  for (var y = low.y; y <= high.y; y++) {
    for (var x = low.x; x <= high.x; x++) {
      let cell = vec2i(x, y);
      // The layer of a cell is its own if it is the newest that covers the cell whole.
      if (atomicLoad(&pixels[cell_index(cell, side)]) > own) { continue; }
      let from_center = clamp(box.middle, vec2f(cell * side) + 0.5, vec2f(cell * side + side) - 0.5) - box.middle;
      let away = from_center / (radii + 0.01);
      if (plot.shape != 1 && dot(away, away) >= 1) { continue; }
      atomicOr(&bits[piece / 32], 1u << (piece % 32));
      return;
    }
  }
  //#else
  // The cells that lie in the rectangle of the marker. Those at the border of the scene count, although a part of them may lie outside of the marker there.
  let low = vec2i(ceil((box.middle - radii + 0.01 - 0.5) / f32(side)));
  let high = vec2i(floor((box.middle + radii - 0.01 + 0.5) / f32(side))) - 1;
  let last = (vec2i(scene.size) - 1) / side;
  for (var y = max(low.y, 0); y <= min(high.y, last.y); y++) {
    for (var x = max(low.x, 0); x <= min(high.x, last.x); x++) {
      let cell = vec2i(x, y);
      let away = (abs(vec2f(cell * side) + 0.5 * f32(side) - box.middle) + 0.5 * f32(side) - 0.5) / (radii - 0.01);
      if (plot.shape != 1 && dot(away, away) >= 1) { continue; }
      let i = cell_index(cell, side);
      if (atomicLoad(&pixels[i]) < own) { atomicMax(&pixels[i], own); }
    }
  }
  //#end
  //#end
}
//#else
// ## Leaving out what newer markers cover
//
// TRIAL: the scene is divided into blocks of 4 x 4 pixels, and each block has a bound: all of its pixels have at least this layer. The numbers of the pixels only
// grow, so a bound stays true once it is found. A marker leaves out the blocks whose bound is above its own layer. The newest markers come first, so most
// of the others are left out after reading a few bounds, however many pixels they cover.
//
// Each group takes `BATCH` markers, first lists those with a block left to write, and then shares these among its invocations.
const EACH = 8u;
const BATCH = 64u * EACH;
var<workgroup> kept: atomic<u32>;
var<workgroup> taken: atomic<u32>;
var<workgroup> list: array<u32, BATCH>;
// A marker wider than a block first looks at the bounds of the tiles of 16 x 16 pixels, each of which is the lowest bound of its blocks.
fn is_wide() -> bool { return any(2 * radii_of() > vec2f(f32(BLOCK))); }
fn tile_bound_of(tile: vec2i) -> u32 { return pixel_count() / 16 + u32(tile.y + 1) * tile_grid().x + u32(tile.x + 1); }
fn raise_tile(tile: vec2i) {
  let bound = tile_bound_of(tile);
  var least = 4294967295u;
  for (var k = 0; k < 16 && least > 0; k++) { least = min(least, atomicLoad(&pixels[bound_of(4 * tile + vec2i(k % 4, k / 4))])); }
  if (least > atomicLoad(&pixels[bound])) { atomicMax(&pixels[bound], least); }
}
fn is_covered(box: Box, own: u32) -> bool {
  if (is_wide()) {
    var is_open = false;
    for (var y = box.low.y / 16; y <= box.high.y / 16 && !is_open; y++) {
      for (var x = box.low.x / 16; x <= box.high.x / 16; x++) {
        if (atomicLoad(&pixels[tile_bound_of(vec2i(x, y))]) < own) { is_open = true; break; }
      }
    }
    if (!is_open) { return true; }
  }
  for (var y = box.low.y / BLOCK; y <= box.high.y / BLOCK; y++) {
    for (var x = box.low.x / BLOCK; x <= box.high.x / BLOCK; x++) {
      if (atomicLoad(&pixels[bound_of(vec2i(x, y))]) < own) { return false; }
    }
  }
  if (is_wide()) {
    for (var y = box.low.y / 16; y <= box.high.y / 16; y++) {
      for (var x = box.low.x / 16; x <= box.high.x / 16; x++) {
        if (atomicLoad(&pixels[tile_bound_of(vec2i(x, y))]) < own) { raise_tile(vec2i(x, y)); }
      }
    }
  }
  return true;
}
// Write a marker into its pixels of a block. If it covers the whole block, its layer is also a bound, and no pixel needs it.
fn write_block(block: vec2i, box: Box, radii: vec2f, own: u32) {
  let bound = bound_of(block);
  let corner = BLOCK * block;
  if (all(box.low <= corner) && all(box.high >= corner + BLOCK - 1)) {
    let away = (abs(vec2f(corner) + 2 - box.middle) + 1.5) / radii;
    if (plot.shape == 1 || dot(away, away) < 1) { atomicMax(&pixels[bound], own); return; }
  }
  let low = max(box.low, corner);
  let size = min(box.high, corner + BLOCK - 1) - low + 1;
  var has_changed = false;
  for (var k = 0; k < size.x * size.y; k++) {
    let place = low + vec2i(k % size.x, k / size.x);
    if (plot.shape != 1 && !is_inside(vec2f(place) + 0.5 - box.middle, radii)) { continue; }
    let i = pixel_count() + index_of(place);
    if (own > atomicLoad(&pixels[i])) { atomicMax(&pixels[i], own); has_changed = true; }
  }
  // A block that a marker leaves as it is may be full. Looking each time takes longer than it saves.
  if (!has_changed && ((own * 2654435761u) >> 30) == 0) {
    var least = 4294967295u;
    for (var k = 0; k < BLOCK * BLOCK && least > 0; k++) {
      least = min(least, atomicLoad(&pixels[pixel_count() + index_of(corner + vec2i(k % BLOCK, k / BLOCK))]));
    }
    if (least > 0) { atomicMax(&pixels[bound], least); }
  }
}
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  if (local == 0) { atomicStore(&kept, 0u); atomicStore(&taken, 0u); }
  workgroupBarrier();
  let before = BATCH * (65535 * group.y + group.x);
  let count = position_count();
  let radii = radii_of();
  for (var k = before + local; k < min(before + BATCH, count); k += 64u) {
    let piece = count - 1 - k;
    let own = first_layer() + piece + 1;
    let box = box_of(piece, radii);
    if (any(box.low > box.high)) { continue; }
    if (is_covered(box, own)) { continue; }
    if (!shows_nothing(color_at(piece))) { list[atomicAdd(&kept, 1)] = piece; }
  }
  workgroupBarrier();
  let number = atomicLoad(&kept);
  let has_tiles = is_wide();
  var own = 0u;
  var box: Box;
  var tile = vec2i(0);
  var block = vec2i(0);
  // The blocks of the marker in this tile, and whether all of these were covered.
  var first = vec2i(0);
  var last = vec2i(-1);
  var is_full = true;
  loop {
    if (own == 0) {
      let k = atomicAdd(&taken, 1);
      if (k >= number) { break; }
      let piece = list[k];
      own = first_layer() + piece + 1;
      box = box_of(piece, radii);
      tile = box.low / 16;
      first = max(box.low / BLOCK, 4 * tile);
      last = min(box.high / BLOCK, 4 * tile + 3);
      block = first;
      is_full = has_tiles;
      start_tiles(box);
      if (has_tiles && atomicLoad(&pixels[tile_bound_of(tile)]) > own) { block.y = last.y + 1; is_full = false; }
    }
    if (block.y <= last.y) {
      if (atomicLoad(&pixels[bound_of(block)]) < own) { write_block(block, box, radii, own); is_full = false; }
      block.x++;
      if (block.x > last.x) { block = vec2i(first.x, block.y + 1); }
    }
    if (block.y > last.y) {
      if (is_full) { raise_tile(tile); }
      tile.x++;
      if (tile.x > box.high.x / 16) { tile = vec2i(box.low.x / 16, tile.y + 1); }
      if (tile.y > box.high.y / 16) { own = 0; continue; }
      first = max(box.low / BLOCK, 4 * tile);
      last = min(box.high / BLOCK, 4 * tile + 3);
      block = first;
      is_full = has_tiles;
      if (has_tiles && atomicLoad(&pixels[tile_bound_of(tile)]) > own) { block.y = last.y + 1; is_full = false; }
    }
  }
}
//#end
//#else
// Each group has 64 markers, and each row of groups 65535 groups, the most that a browser allows.
@compute @workgroup_size(64) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let piece = 64 * (65535 * group.y + group.x) + local;
  if (piece >= position_count()) { return; }
  let point = position_at(piece);
  let size = abs(plot.scale.xy * size_at(piece));
  if (!is_point(point) || any(size < vec2f(1e-9))) { return; }
  //#if CUT
  for (var k = 0u; k < clip_planes_count(); k++) {
    if (inside_plane(point, k) < 0) { return; }
  }
  //#end
  // The center is that of the shader for markers, `shapes.wgsl`, in fewer steps: the marker is not turned, so its sides are those of the screen.
  let markerspace = scene.to_clip[u32(plot.markerspace)];
  let clip = to_clip(point);
  let from = scene.from_clip[u32(plot.markerspace)];
  let center = clip / dot(vec4f(from[0].w, from[1].w, from[2].w, from[3].w), clip) + markerspace * vec4f(plot.scale * marker_offset_at(piece), 0);
  if (!(center.w > 1e-5)) { return; }
  let depth = piece_depth(piece, center.z, center.w, plot.depth_shift) / center.w;
  if (!(depth >= 0 && depth <= 1)) { return; }
  let sides = sides_of(size_at(piece), center.w);
  let first = first_pixel(center, sides);
  var low = max(first, vec2f(0));
  var high = min(first + sides, scene.size);
  if (any(low >= high)) { return; }
  //#if SOME_LARGE
  if (any(sides > vec2f(MOST_PIXELS))) {
    atomicOr(&bits[piece / 32], 1u << (piece % 32));
    return;
  }
  //#end
  //#if SECOND
  //#else
  let last = vec2u(vec2i(high) - 1 + i32(MARGIN)) / TILE;
  for (var tile = vec2u(vec2i(first) + i32(MARGIN)) / TILE; tile.y <= last.y; tile.y++) {
    for (var x = tile.x; x <= last.x; x++) {
      let i = number_of(vec2u(x, tile.y));
      if (atomicLoad(&pixels[i]) == 0 && atomicExchange(&pixels[i], 1) == 0) {
        let list = number_of(vec2u(0)) + tile_count();
        atomicStore(&pixels[list + atomicAdd(&pixels[list + tile_count()], 1)], tile.y * tile_grid().x + x);
      }
    }
  }
  //#end
  //#if ONE_PIXEL
  low = first;
  high = first + 1;
  //#end
  // Without the inversion, the order of the bits is that of the depths, because no depth is negative.
  let own = ~bitcast<u32>(depth);
  for (var y = i32(low.y); y < i32(high.y); y++) {
    for (var x = i32(low.x); x < i32(high.x); x++) {
      let i = index_of(vec2i(x, y));
      //#if SECOND
      // The two computations may round a depth in another way. Of two markers at the same depth, the later one is on top.
      if (own >= atomicLoad(&pixels[i]) - 2 && !shows_nothing(color_at(piece))) { atomicMax(&pixels[pixel_count() + i], markers_before() + piece + 1); }
      //#else
      if (own > atomicLoad(&pixels[i]) && !shows_nothing(color_at(piece))) { atomicMax(&pixels[i], own); }
      //#end
    }
  }
}
//#end
//#else
//#if SECOND
// Empty the tiles of the last frame, and their list. Each invocation empties a row of a tile, and no other one writes there.
@compute @workgroup_size(TILE) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let list = number_of(vec2u(0)) + tile_count();
  let tile = vec2u(pixels[list + group.x] % tile_grid().x, pixels[list + group.x] / tile_grid().x);
  let start = (TILE * tile.y + local) * grid_size().x + TILE * tile.x;
  //#if SHAPED
  //#if SOME_LARGE
  let cells = TILE / u32(cell_side());
  let wides = TILE / u32(tile_side());
  for (var x = 0u; x < cells && local < cells; x++) { pixels[index_in(vec2u(cells * tile.x + x, cells * tile.y + local), cell_side())] = 0; }
  for (var x = 0u; x < wides && local < wides; x++) { pixels[tiles_start() + (wides * tile.y + local) * wides * tile_grid().x + wides * tile.x + x] = 0; }
  //#end
  //#end
  for (var i = start; i < start + TILE; i++) {
    //#if SHAPED
    pixels[pixel_count() + by_blocks(TILE * tile + vec2u(i - start, local), grid_size().x)] = 0;
    //#else
    pixels[i] = 0;
    pixels[pixel_count() + i] = 0;
    //#end
    //#if SPREADS
    if (i % 4 == 0) { pixels[2 * pixel_count() + i / 4] = 0; }
    //#end
  }
  //#if SOME_LARGE
  //#else
  //#if SHAPED
  // The bounds of a tile are 4 x 4 numbers.
  if (local < 16) { pixels[(4 * tile.y + local / 4) * (grid_size().x / 4) + 4 * tile.x + local % 4] = 0; }
  if (local == 0) { pixels[pixel_count() / 16 + tile.y * tile_grid().x + tile.x] = 0; }
  //#end
  //#end
  if (local == 0) { pixels[number_of(tile)] = 0; }
  if (local == 0 && group.x == 0) { pixels[list + tile_count()] = 0; }
}
//#else
fn number_at(i: u32) -> u32 {
  //#if THIRD
  return atomicLoad(&pixels[i]);
  //#else
  return pixels[i];
  //#end
}
fn sides_of_all() -> vec2u { return min(vec2u(sides_of(plot.size, scene.to_clip[u32(plot.markerspace)][3].w)), vec2u(LONGEST_SIDE)); }
// The nearer of two markers, each given by the pixel where it begins and the inverted depth there. At the same depth, the later one is on top.
// Two empty pixels are the same depth too, and most pixels are empty, so the check for zero saves much reading.
fn nearer(a: vec2u, b: vec2u) -> vec2u {
  if (b.y > a.y || (b.y == a.y && b.y != 0 && number_at(pixel_count() + b.x) > number_at(pixel_count() + a.x))) { return b; }
  return a;
}

//#if SPREADS
// How far to the left of this pixel, from 0 to 15, the nearest marker of its row begins, plus 16 times how far above it the nearest of these begins.
fn steps_at(i: u32) -> u32 { return (number_at(2 * pixel_count() + i / 4) >> (8 * (i % 4))) & 255; }
//#end

//#if THIRD
//#if SHAPED
//#if SOME_LARGE
@compute @workgroup_size(TILE) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let number = number_at(number_of(vec2u(0)) + tile_count() + group.x);
  let wides = TILE / u32(tile_side());
  if (local >= wides * wides) { return; }
  let each = tile_side() / cell_side();
  let tile = vec2i(wides * vec2u(number % tile_grid().x, number / tile_grid().x) + vec2u(local % wides, local / wides)) - i32(MARGIN) / tile_side();
  var least = 4294967295u;
  for (var k = 0; k < each * each && least > 0; k++) {
    let cell = each * tile + vec2i(k % each, k / each);
    // A cell outside of the scene hides nothing and is never seen.
    if (any(cell < vec2i(0)) || any(cell * cell_side() >= vec2i(scene.size))) { continue; }
    least = min(least, number_at(cell_index(cell, cell_side())));
  }
  atomicStore(&pixels[index_of_tile(tile, tile_side())], least);
}
//#end
//#else
// A line of pixels: a row, or with `DOWN` a column. `along` is the place in it.
fn cell_at(along: u32, line: u32) -> u32 {
  //#if DOWN
  return along * grid_size().x + line;
  //#else
  return line * grid_size().x + along;
  //#end
}
// The pixel where the nearest marker begins that reaches this place so far, and what `pixels` has there.
fn nearest_at(along: u32, line: u32) -> vec2u {
  var i = cell_at(along, line);
  //#if DOWN
  i -= steps_at(i) & 15;
  //#end
  return vec2u(i, number_at(i));
}
// Divide each line into runs as long as a marker. The marker that covers a place then begins in the run of that place, up to there, or in the run before it, after there:
//
//     run before             run of this place
//     .  .  .  [ .  .  . ]   [ .  .  .  x ]  .  .        markers of 6 pixels
//
// So `before` has the nearest marker from each place of the run before to its end, and one walk over the run finds the rest. Each invocation does this for a line of
// a tile, where the first run begins with the tile.
var<private> before: array<vec2u, LONGEST_SIDE + 1>;
@compute @workgroup_size(TILE) fn main(@builtin(workgroup_id) group: vec3u, @builtin(local_invocation_index) local: u32) {
  let number = number_at(number_of(vec2u(0)) + tile_count() + group.x);
  var corner = TILE * vec2u(number % tile_grid().x, number / tile_grid().x);
  var side = sides_of_all().x;
  //#if DOWN
  corner = corner.yx;
  side = sides_of_all().y;
  //#end
  let line = corner.y + local;
  let end = corner.x + TILE;
  for (var k = 0u; k < side && corner.x > 0; k++) { before[k] = nearest_at(corner.x - side + k, line); }
  for (var start = corner.x; start < end; start += side) {
    for (var k = side - 1; k > 0; k--) { before[k - 1] = nearer(before[k - 1], before[k]); }
    var nearest = vec2u(0);
    for (var k = 0u; k < side && start + k < end; k++) {
      let own = nearest_at(start + k, line);
      nearest = nearer(nearest, own);
      let cell = cell_at(start + k, line);
      let found = nearer(nearest, before[k + 1]);
      //#if DOWN
      let steps = (cell - found.x) / grid_size().x * 16;
      //#else
      let steps = cell - found.x;
      //#end
      if (found.y != 0 && steps != 0) { atomicOr(&pixels[2 * pixel_count() + cell / 4], steps << (8 * (cell % 4))); }
      before[k] = own;
    }
  }
}
//#end
//#else
// The nearest marker that covers a place, as for `nearer`.
fn nearest_marker(place: vec2i) -> vec2u {
  //#if ONE_PIXEL
  //#if SPREADS
  var i = index_of(place);
  i -= (steps_at(i) >> 4) * grid_size().x;
  i -= steps_at(i) & 15;
  return vec2u(i, pixels[i]);
  //#else
  var nearest = vec2u(0);
  let sides = vec2i(sides_of_all());
  for (var y = 0; y < sides.y; y++) {
    for (var x = 0; x < sides.x; x++) {
      let i = index_of(place - vec2i(x, y));
      nearest = nearer(nearest, vec2u(i, pixels[i]));
    }
  }
  return nearest;
  //#end
  //#else
  let i = index_of(place);
  return vec2u(i, pixels[i]);
  //#end
}

struct Corner { @builtin(position) at: vec4f }
// A square for each tile that a marker touches.
@vertex fn vs(@builtin(vertex_index) corner: u32, @builtin(instance_index) i: u32) -> Corner {
  let tile = vec2u(i % tile_grid().x, i / tile_grid().x);
  if (pixels[number_of(tile)] == 0) { return Corner(NOWHERE); }
  let place = vec2f(TILE * (tile + vec2u(corner >> 1, corner & 1))) - f32(MARGIN);
  return Corner(vec4f((clamp(place, vec2f(0), scene.size) / scene.size * 2 - 1) * vec2f(1, -1), 0, 1));
}
//#if SHAPED
@fragment fn fs(in: Corner) -> Painted {
  let place = vec2i(in.at.xy - scene.corner);
  // A bound is the layer of a marker that covers the whole block, or no more than the lowest in it.
  let layer = max(pixels[pixel_count() + index_of(place)], pixels[bound_of(place / BLOCK)]);
  // The highest layer of a plot before this one, or of one after it.
  if (layer <= first_layer() || layer > first_layer() + position_count()) { discard; }
  let marker = layer - 1 - first_layer();
  var out: Painted;
  //#if NUMBERS
  out.part = numbered(marker);
  //#else
  out.color = vec4f(final_color(color_at(marker)).rgb, 1);
  //#if EDGES
  let p = vec2f(place) + 0.5 - center_at(marker);
  let radii = radii_of();
  if (plot.shape == 1) { out.color.a = edges_of_square(vec2f(p.x, -p.y) / radii, vec2f(1 / radii.x, 0), vec2f(0, -1 / radii.y)); }
  else { out.color.a = edges_of_circle(p, radii); }
  //#end
  //#end
  out.depth = piece_depth(marker, 0, 1, plot.depth_shift);
  return out;
}
//#else
@fragment fn fs(in: Corner) -> Painted {
  let nearest = nearest_marker(vec2i(in.at.xy - scene.corner));
  if (nearest.y == 0) { discard; }
  var out: Painted;
  // The number of a marker of a plot before this one gets very large here.
  let marker = pixels[pixel_count() + nearest.x] - 1 - markers_before();
  if (marker >= 65536u * u32(plot.before.z) + u32(plot.before.w)) { discard; }
  //#if NUMBERS
  out.part = numbered(marker);
  //#else
  out.color = vec4f(final_color(color_at(marker)).rgb, 1);
  //#end
  out.depth = bitcast<f32>(~nearest.y);
  return out;
}
//#end
//#end
//#end
//#end

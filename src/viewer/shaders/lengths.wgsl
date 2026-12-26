// The distance along a dashed line to each of its points, in pixels. It starts again after a missing point.
//
// Three computations follow each other, because the graphics card works on many points at once. They cut the line into
// blocks of 1024 points. A line of one block needs only the first computation:
//
//     FIRST    in each block, add up the distances from its start     0 3 7 9 │ 2 4 9 11 │ 1 5 6 8     sums: 9 11 8
//     SECOND   add up the sums of the blocks before each block                                         sums: 0 9 20
//     THIRD    add the sum of a block to its points                   0 3 7 9 │ 11 13 18 20 │ 21 25 26 28
//
// Behind the lengths, the array has one number for each block: its sum, or -1 minus the sum since its last gap.

const BLOCK = 1024u;

//#if FIRST
fn on_screen(i: u32) -> vec3f {
  let p = position_at(i);
  let clip = to_clip(p);
  return vec3f(to_pixels(clip), select(0.0, 1.0, is_point(p) && clip.w > 1e-5));
}

@compute @workgroup_size(64) fn main(@builtin(global_invocation_id) id: vec3u) {
  let count = position_count();
  let start = id.x * BLOCK;
  if (start >= count) { return; }
  var before = on_screen(max(start, 1u) - 1u);
  var gap = false;
  var sum = 0.0;
  for (var i = start; i < min(start + BLOCK, count); i++) {
    let here = on_screen(i);
    if (before.z * here.z > 0) { sum += distance(before.xy, here.xy); } else { sum = 0; gap = true; }
    lengths[i] = select(sum, -1 - sum, gap && count > BLOCK);
    before = here;
  }
  lengths[count + id.x] = select(sum, -1 - sum, gap);
}
//#end

//#if SECOND
@compute @workgroup_size(1) fn main() {
  let count = position_count();
  var sum = 0.0;
  for (var i = count; i < arrayLength(&lengths); i++) {
    let own = lengths[i];
    lengths[i] = sum;
    sum = select(sum + own, -1 - own, own < 0);
    // The length of a line of a million points has too many digits for a decimal number of the graphics card. Whole periods of the dashes don't matter.
    if (!EACH_WIDTH) { sum %= 1024 * max(scene.px * plot.share_of_width * width_at(0) * plot.pattern_length, 1e-4); }
  }
}
//#end

//#if THIRD
@compute @workgroup_size(256) fn main(@builtin(global_invocation_id) id: vec3u) {
  let count = position_count();
  if (id.x >= count) { return; }
  let own = lengths[id.x];
  lengths[id.x] = select(own + lengths[count + id.x / BLOCK], -1 - own, own < 0);
}
//#end

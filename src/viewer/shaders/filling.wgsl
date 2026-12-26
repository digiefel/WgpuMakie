// Copies the values of a volume from their buffer to a texture. In a texture, values that are near each other in the volume lie near each other in memory
// too, and the graphics card mixes the eight around a place in one step.
@group(0) @binding(0) var<storage, read> numbers: array<f32>;
@group(0) @binding(1) var texture: texture_storage_3d<r32float, write>;

@compute @workgroup_size(4, 4, 4) fn main(@builtin(global_invocation_id) cell: vec3u) {
  let counts = textureDimensions(texture);
  if (any(cell >= counts)) { return; }
  textureStore(texture, cell, vec4f(numbers[cell.x + counts.x * (cell.y + counts.y * cell.z)]));
}

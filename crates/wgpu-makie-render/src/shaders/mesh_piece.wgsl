// A piece of a mesh: triangles that follow each other, as `mesh_pieces` in gpu_resources.rs cuts them.
struct MeshPiece {
    low: vec3<f32>,  // the box around them
    first: u32,      // where their corners begin among all corners
    high: vec3<f32>,
    layer: u32,      // the highest layer of a triangle
};
// One more follows the last piece, for the end of its corners.
@group(PLOT) @binding(5) var<storage, read> mesh_pieces: array<MeshPiece>;

// The number of corners of the pieces of a word, for the bits that are set.
fn size_of(word: u32, bits: u32) -> u32 {
    var size = 0u;
    for (var left = bits; left != 0u; left &= left - 1u) {
        let piece = word * 32u + firstTrailingBit(left);
        size += mesh_pieces[piece + 1u].first - mesh_pieces[piece].first;
    }
    return size;
}

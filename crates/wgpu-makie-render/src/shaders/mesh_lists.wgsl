// The same as lists.wgsl, which comes before this file, for a mesh. Its lists hold the corners of the triangles,
// so that the graphics card reads them as an index buffer.

@group(1) @binding(6) var<storage, read> corners: array<u32>;

// How many corners each of the 32 words of a group adds to each list.
var<workgroup> sizes: array<vec2<u32>, 32>;

// The first number of a draw call is that of the corners.
@compute @workgroup_size(1)
fn cs_mesh_places() {
    let sum = find_places();
    draws[0] = sum.x;
    draws[5] = sum.y;
}

@compute @workgroup_size(32)
fn cs_mesh_lists(@builtin(workgroup_id) group: vec3<u32>, @builtin(local_invocation_index) local: u32) {
    let word = group.x * 32u + local;
    let exists = word < arrayLength(&visible);
    if (exists) {
        sizes[local] = vec2<u32>(size_of(word, visible[word]), size_of(word, missing[word]));
    }
    workgroupBarrier();
    if (!exists) {
        return;
    }
    var at = counts[group.x];
    for (var before = 0u; before < local; before++) {
        at += sizes[before];
    }
    for (var bits = visible[word]; bits != 0u; bits &= bits - 1u) {
        let piece = word * 32u + firstTrailingBit(bits);
        for (var k = mesh_pieces[piece].first; k < mesh_pieces[piece + 1u].first; k++) {
            visible_list[at.x] = corners[k];
            at.x++;
        }
    }
    for (var bits = missing[word]; bits != 0u; bits &= bits - 1u) {
        let piece = word * 32u + firstTrailingBit(bits);
        for (var k = mesh_pieces[piece].first; k < mesh_pieces[piece + 1u].first; k++) {
            missing_list[at.y] = corners[k];
            at.y++;
        }
    }
}

// Turn the bits that `cs_test` of cull.wgsl leaves into a list of the visible pieces for the graphics card. The
// pieces keep their order, because of two at the same depth the later one is on top.

@group(0) @binding(0) var<storage, read> visible: array<u32>;
// For each group of 1024 pieces, how many numbers it adds to the list, and then where they begin there.
@group(0) @binding(1) var<storage, read_write> counts: array<u32>;
@group(0) @binding(2) var<storage, read_write> list: array<u32>;
// The five arguments of the draw call. The second is the number of pieces.
@group(0) @binding(3) var<storage, read_write> draw: array<u32, 5>;

// Where each group of 1024 pieces begins in the list. The result is the length of the list.
fn find_places() -> u32 {
    var sum = 0u;
    for (var group = 0u; group < arrayLength(&counts); group++) {
        let count = counts[group];
        counts[group] = sum;
        sum += count;
    }
    return sum;
}

@compute @workgroup_size(1)
fn cs_places() {
    draw[1] = find_places();
}

@compute @workgroup_size(32)
fn cs_lists(@builtin(workgroup_id) group: vec3<u32>, @builtin(local_invocation_index) local: u32) {
    let word = group.x * 32u + local;
    if (word >= arrayLength(&visible)) {
        return;
    }
    var at = counts[group.x];
    for (var before = group.x * 32u; before < word; before++) {
        at += countOneBits(visible[before]);
    }
    for (var bits = visible[word]; bits != 0u; bits &= bits - 1u) {
        list[at] = word * 32u + firstTrailingBit(bits);
        at++;
    }
}

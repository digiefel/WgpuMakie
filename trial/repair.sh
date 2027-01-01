# Never merged: bash repair.sh <checkout> lines|markers|onestep
f=$1/src/viewer
case $2 in
lines) perl -pi -e 's/(direction\.x \* step\.y - direction\.y \* step\.x\)) <= HALF_PIXEL/$1 <= 0.25/' $f/shaders/thinning.wgsl;;
markers) perl -pi -e 's/select\(7u, 6u, scene\.px >= 1\.5\)/7u/' $f/shaders/hidden.wgsl; perl -pi -e 's/core\.px >= 1\.5f0 \? TILE\^2 : 4 \* TILE\^2/4 * TILE^2/' $f/large.jl;;
onestep) perl -pi -e 's/count_pieces\(core, plot\) \+ 1 > WAVE0_MAX && \(plot\.selection\.was_dense = true\)/nothing/' $f/large.jl;;
esac
git -C $1 diff --stat

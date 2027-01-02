#!/bin/sh
# Times scatter! without an edge with #184 and with the trial that smooths 2D markers while they are drawn. After run.sh, with the same folder: sh smooth.sh <folder>
set -e
here=$(cd "$(dirname "$0")" && pwd); cd "$1"; work=$PWD
if [ ! -d smooth ]; then
  cd main; git fetch -q origin claude/2d-markers-smoothed-on-shrink-trial; git worktree add -q --detach ../smooth ee68e43
  cp Manifest*.toml ../smooth/; cp gen/core/Manifest*.toml ../smooth/gen/core/; cd ..
  julia --project=smooth/gen/core smooth/gen/core/build.jl library; julia --project=smooth -e 'using WgpuMakie'
fi
for v in shrink smooth smooth shrink; do julia --project=$v "$here/times.jl" $v "$work/smooth.txt" markers; done

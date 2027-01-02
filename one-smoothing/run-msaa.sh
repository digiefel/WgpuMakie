#!/bin/sh
# Times PR 184 (f016c06, gbaa) against msaa that leaves 2D lines as they are (6a39134), two rounds:
#   sh run-msaa.sh <empty folder>      results in <folder>/msaa.txt
set -e
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; cd "$1"; work=$PWD
if [ ! -f built ]; then
  git clone -q https://github.com/digiefel/WgpuMakie pr184; cd pr184; git fetch -q origin compact-large-plots claude/msaa-once-per-pixel-on-184-trial
  git checkout -q f016c06; git worktree add -q --detach ../msaa 6a39134
  julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'; julia --project=. -e 'using Pkg; Pkg.instantiate()'
  cp Manifest*.toml ../msaa/; cp gen/core/Manifest*.toml ../msaa/gen/core/; cd ..
  for v in pr184 msaa; do julia --project=$v/gen/core $v/gen/core/build.jl library; julia --project=$v -e 'using WgpuMakie'; done
  touch built
fi
for round in 1 2; do for v in "pr184 0" "msaa 1"; do
  set -- $v; export MSAA=$2
  THIN=1 julia --project=$1 "$here/figs-times.jl" $1 "$work/msaa.txt" || echo "$1 | thin | FAILED" | tee -a msaa.txt
  for group in lines markers space; do [ $round = 2 ] && [ $group != lines ] && continue; julia --project=$1 "$here/times.jl" $1 "$work/msaa.txt" $group || echo "$1 | $group | FAILED" | tee -a msaa.txt; done
done; done

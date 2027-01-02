#!/bin/sh
# Times PR 184 (f016c06) as it is and with msaa, and on top of it msaa with one calculation per pixel and drawing in two steps:
#   sh run.sh <empty folder>      results in <folder>/results.txt and figures.txt
set -e
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; cd "$1"; work=$PWD
if [ ! -f built ]; then
  git clone -q https://github.com/digiefel/WgpuMakie pr184; cd pr184; git fetch -q origin compact-large-plots claude/msaa-once-per-pixel-on-184-trial claude/insides-then-edges-on-184-trial
  git checkout -q f016c06; git worktree add -q --detach ../msaa 42f80b76873f2e7c5ad5d4a6ec181a64b891fb99; git worktree add -q --detach ../two 58a4f5eae7f862249da7b3b4e0352ac7d54ea6b1
  julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'; julia --project=. -e 'using Pkg; Pkg.instantiate()'
  for v in pr184 msaa two; do
    [ $v = pr184 ] || { cp Manifest*.toml ../$v/; cp gen/core/Manifest*.toml ../$v/gen/core/; }
    julia --project=../$v/gen/core ../$v/gen/core/build.jl library; julia --project=../$v -e 'using WgpuMakie'
  done
  cd ..; touch built
fi
for group in ${GROUPS_TO_TIME:-thin figures markers space small lines}; do for v in "gbaa pr184 0" "msaa-today pr184 1" "msaa-new msaa 1" "two-steps two 0"; do
  set -- $v
  [ $group = lines ] && [ $1 = two-steps ] && continue   # 2D lines are drawn as today there
  echo "== $group, $1, $(date +%H:%M:%S)"
  if [ $group = thin ]; then THIN=1 MSAA=$3 julia --project="$work/$2" "$here/figs-times.jl" "$1" "$work/figures.txt" || echo "$1 | thin | FAILED" | tee -a "$work/figures.txt"
  elif [ $group = figures ]; then MSAA=$3 julia --project="$work/$2" "$here/figs-times.jl" "$1" "$work/figures.txt" || echo "$1 | figures | FAILED" | tee -a "$work/figures.txt"
  else MSAA=$3 julia --project="$work/$2" "$here/times.jl" "$1" "$work/results.txt" "$group" || echo "$1 | $group | FAILED" | tee -a "$work/results.txt"; fi
done; done

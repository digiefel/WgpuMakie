#!/bin/sh
# Times today's default and msaa (main f29b95e), msaa with one calculation per pixel (81a0232), and drawing in two steps (e26e8ea):
#   sh run.sh <empty folder>      results in <folder>/results.txt
set -e
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; cd "$1"; work=$PWD
if [ ! -f built ]; then
  git clone -q https://github.com/digiefel/WgpuMakie main; cd main; git checkout -q f29b95e
  git fetch -q origin claude/msaa-once-per-pixel-trial claude/insides-then-edges-trial
  git worktree add -q --detach ../msaa 81a0232; git worktree add -q --detach ../two e26e8ea
  julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'; julia --project=. -e 'using Pkg; Pkg.instantiate()'
  for v in main msaa two; do
    [ $v = main ] || { cp Manifest*.toml ../$v/; cp gen/core/Manifest*.toml ../$v/gen/core/; }
    julia --project=../$v/gen/core ../$v/gen/core/build.jl library; julia --project=../$v -e 'using WgpuMakie'
  done
  cd ..; touch built
fi
for group in ${GROUPS_TO_TIME:-markers small space lines}; do for v in "default main 0" "msaa-today main 1" "msaa-new msaa 1" "two-steps two 0"; do
  set -- $v
  [ $group = lines ] && [ $1 = two-steps ] && continue   # 2D lines are drawn as today there
  echo "== $group, $1, $(date +%H:%M:%S)"
  MSAA=$3 julia --project="$work/$2" "$here/times.jl" "$1" "$work/results.txt" "$group" || echo "$1 | $group | FAILED" | tee -a "$work/results.txt"
done; done

#!/bin/sh
# Times three versions of WgpuMakie, two rounds: sh run.sh <empty folder>
#   main   407eda8        three   main with #174, #175 and #181        shrink   #184 with the smaller web viewer (branch shrink-web-viewer)
set -e
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; cd "$1"; work=$PWD
if [ ! -f built ]; then
  git clone -q https://github.com/digiefel/WgpuMakie main; cd main; git checkout -q 407eda8
  git fetch -q origin pull/174/head pull/175/head pull/181/head shrink-web-viewer
  git worktree add -q --detach ../three 407eda8; git worktree add -q --detach ../shrink dede6c2
  (cd ../three; for c in 735bbf19 27f25857 12997112; do git -c user.name=trial -c user.email=trial@example.com merge -q --no-edit $c; done)
  julia --project=gen/core -e 'using Pkg; Pkg.instantiate()'; julia --project=. -e 'using Pkg; Pkg.instantiate()'
  for v in main three shrink; do
    [ $v = main ] || { cp Manifest*.toml ../$v/; cp gen/core/Manifest*.toml ../$v/gen/core/; }
    julia --project=../$v/gen/core ../$v/gen/core/build.jl library; julia --project=../$v -e 'using WgpuMakie'
  done
  cd ..; touch built
fi
for round in 1 2; do for group in ${GROUPS_TO_TIME:-edges markers}; do
  for v in $([ $round = 1 ] && echo ${VERSIONS:-main shrink} || echo ${VERSIONS:-main shrink} | tr ' ' '\n' | sort -r); do
    echo "== round $round, $group, $v, $(date +%H:%M:%S)"
    julia --project="$work/$v" "$here/times.jl" "$v" "$work/results.txt" "$group" || echo "$v | $group | FAILED" | tee -a "$work/results.txt"
  done
done; done

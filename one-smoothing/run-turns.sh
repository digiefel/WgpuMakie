#!/bin/sh
# Times the repair of sharp turns (f09aa45f36bf977bf61aab1d138f2dc234c4e467) against PR 184, which it is made on. Uses the folder that run.sh has built:
#   sh run-turns.sh <that folder>      results in <folder>/turns.txt
set -e
here=$(cd "$(dirname "$0")" && pwd); cd "$1"; work=$PWD
if [ ! -f built-turns ]; then
  cd pr184; git fetch -q origin claude/sharp-turns-trial; git worktree add -q --detach ../turns f09aa45f36bf977bf61aab1d138f2dc234c4e467; cp Manifest*.toml ../turns/; cp gen/core/Manifest*.toml ../turns/gen/core/; cd ..
  julia --project=turns/gen/core turns/gen/core/build.jl library; julia --project=turns -e 'using WgpuMakie'; touch built-turns
fi
echo "holes at 150 sharp turns:" >> turns.txt; julia --project=pr184 "$here/hole.jl" x 0 | tail -8 | tee -a turns.txt
for round in 1 2; do for v in pr184 turns; do
  THIN=1 ONLY=iv,sweeps,noisy julia --project=$v "$here/figs-times.jl" $v "$work/turns.txt" || echo "$v | thin | FAILED" | tee -a turns.txt
  julia --project=$v "$here/times.jl" $v "$work/turns.txt" lines || echo "$v | lines | FAILED" | tee -a turns.txt
done; done

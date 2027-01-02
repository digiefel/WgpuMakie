# Never merged: how evenly markers are smoothed on this computer's graphics card, in main, with the repaired gbaa, and in the trial. Usage: sh trial/run.sh <empty folder>
set -e
here=$(cd "$(dirname "$0")/.." && pwd); mkdir -p "$1"; work=$(cd "$1" && pwd)
for v in main:407eda8 repaired:b21ea5d trial:ee68e431d47bfde9610b7c1f3ac1fd3fdfd148b2; do
  name=${v%%:*}; git clone -q https://github.com/digiefel/WgpuMakie "$work/$name"; cd "$work/$name"; git checkout -q "${v#*:}"
  julia --project=gen/core -e 'using Pkg; Pkg.instantiate()' > /dev/null 2>&1; julia --project=. -e 'using Pkg; Pkg.instantiate()' > /dev/null 2>&1
  julia --project=gen/core gen/core/build.jl library > build.log 2>&1 || { tail -20 build.log; exit 1; }
  julia --project=. "$here/trial/sweep.jl" "$name" | tee -a "$work/results.txt"
done

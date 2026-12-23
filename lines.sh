# Time lines in space and balls with the Julia viewer, twice each: whole, in parts, and with its own limits.
for turn in 1 2; do for limit in 4000000000 1000 0; do
  echo "== turn $turn, limit $limit"
  WGPUMAKIE_FEWEST_PIECES=$limit julia --project=. --heap-size-hint=4G large-plots.jl julia "(250|500),000 points, lines in space|1M points, lines in space|(50|100|200),000 balls"
done; done > lines.txt 2>&1

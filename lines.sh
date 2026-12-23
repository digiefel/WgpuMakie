# Time lines in space, twice each: with the viewer in Rust, and with the Julia viewer whole and in parts.
which="(500,000|1M|3M) points, lines in space"
for turn in 1 2; do
  echo "== turn $turn, rust"; julia --project=. --heap-size-hint=4G large-plots.jl rust "$which"
  for limit in 4000000000 1000; do
    echo "== turn $turn, julia, limit $limit"
    WGPUMAKIE_FEWEST_PIECES=$limit julia --project=. --heap-size-hint=4G large-plots.jl julia "$which"
  done
done > lines.txt 2>&1

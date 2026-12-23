# Time lines in space and balls, twice each: with the viewer in Rust, and with the Julia viewer's library before and after the change of the lines.
cp native/wgpu_makie_desktop.dylib after.dylib
for turn in 1 2; do
  echo "== turn $turn, rust"; julia --project=. --heap-size-hint=4G large-plots.jl rust "lines in space|balls"
  for build in before after; do for limit in none 4000000000 1000; do
    cp $build.dylib native/wgpu_makie_desktop.dylib
    echo "== turn $turn, $build, limit $limit"
    if [ $limit = none ]; then julia --project=. --heap-size-hint=4G large-plots.jl julia "lines in space|balls"
    else WGPUMAKIE_FEWEST_PIECES=$limit julia --project=. --heap-size-hint=4G large-plots.jl julia "lines in space|balls"; fi
  done; done
done > lines.txt 2>&1
cp after.dylib native/wgpu_makie_desktop.dylib

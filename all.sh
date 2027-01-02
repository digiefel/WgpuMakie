#!/bin/sh
# Measures the home page and all demos: sh all.sh <address of the website> <folder for the results> [runs: safari-first safari-later safari-limit chrome]
# PAGES has the demos to measure after the home page. Without it, all of them.
# A first visit compiles all shaders, so it needs an app with a name that macOS has never seen.
set -e
cd "$(dirname "$0")"; site=$1; out=$2; shift 2; mkdir -p "$out"
demos=${PAGES-"demos/wind-tunnel/ demos/living-blob/ demos/surface-and-meshes/ demos/four-panels/ demos/how-a-plot-gets-drawn/"}
app=$out/Website.app/Contents; mkdir -p "$app/MacOS"
[ -f "$app/Info.plist" ] || cat > "$app/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>test.website.t$(date +%s)</string><key>CFBundleExecutable</key><string>measure</string><key>CFBundlePackageType</key><string>APPL</string><key>LSBackgroundOnly</key><true/><key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict></dict></plist>
P
[ -f "$app/MacOS/measure" ] || swiftc -O measure.swift -o "$app/MacOS/measure"
for part in "$@"; do
  for page in "" $demos; do
    name=$part-$(basename "${page:-home}")
    case $part in
      safari-first) [ -n "$page" ] || "$app/MacOS/measure" "$site$page" probe.js fast > "$out/$name.txt" || true;;
      safari-later) "$app/MacOS/measure" "$site$page" probe.js fast > "$out/$name.txt" || true;;
      safari-limit) [ -n "$page" ] || "$app/MacOS/measure" "$site$page" probe.js safari > "$out/$name.txt" || true;;
      chrome) node chrome.mjs "$site$page" probe.js > "$out/$name.txt" || true;;
    esac
    [ -f "$out/$name.txt" ] && { echo "== $name"; tail -1 "$out/$name.txt"; } || true
  done
done

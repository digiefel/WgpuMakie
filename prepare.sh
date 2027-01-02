#!/bin/sh
# Two copies of the website to serve from this computer: `online` with the figures that are online, and `new` with the renderer of the branch shrink-web-viewer.
#   sh prepare.sh <empty folder>
set -e
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1"; cd "$1"
git clone -q --depth 1 -b website https://github.com/digiefel/WgpuMakie online; rm -rf online/.git; mkdir online/figures
while read -r file; do printf 'url = "https://digiefel.github.io/WgpuMakie/figures/%s"\noutput = "online/figures/%s"\n' "$file" "$file"; done < "$here/figures.txt" > list
curl -sfZ --parallel-max 16 --create-dirs -K list || echo "three files exist only in the new version"
cp -R online new; tar xzf "$here/changed.tgz" -C new/figures; cmp -s online/figures/viewer.js new/figures/viewer.js && echo "WRONG: both have the same renderer" || echo "ready"

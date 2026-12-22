#!/bin/sh
# Collect the licenses that go with the built viewers: the license of WgpuMakie, and those of the
# Rust crates, the fonts and the Rust standard library that the viewers contain.
#
#     sh crates/licenses.sh OUT
#
# The script writes three files to the folder OUT:
#
#     LICENSE                        the license of WgpuMakie
#     THIRD_PARTY_LICENSES.txt       the crates and the fonts
#     RUST_LIBRARY_LICENSES.html     the Rust standard library, from the Rust toolchain
#
# Needs jq and cargo-about, whose settings are in about.toml. It fails if a crate has a license that
# about.toml does not accept.
set -eu
CRATES="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$1"
OUT="$(cd "$1" && pwd)"
cd "$CRATES"
cp ../LICENSE "$OUT/LICENSE"
cargo about generate --locked --fail about.hbs -o "$OUT/THIRD_PARTY_LICENSES.txt"
# The crate epaint_default_fonts holds one text file for each of its fonts, with the copyright notice
# of the font. cargo-about leaves out some of them.
fonts="$(cargo metadata --format-version 1 --locked |
  jq -er '.packages[] | select(.name == "epaint_default_fonts") | .manifest_path | rtrimstr("Cargo.toml")')fonts"
for text in "$fonts"/*.txt; do
  printf '\n%s\nFont: %s\n%s\n\n' "$(printf '=%.0s' $(seq 80))" "$(basename "$text" .txt)" "$(printf '=%.0s' $(seq 80))"
  cat "$text"
done >> "$OUT/THIRD_PARTY_LICENSES.txt"
cp "$(rustc --print sysroot)/share/doc/rust/COPYRIGHT-library.html" "$OUT/RUST_LIBRARY_LICENSES.html"

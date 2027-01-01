#!/bin/zsh
# Build what Kelp hears and speaks with (KelpVoice.xcframework) into Vendor/: TinyASR and Pokka, both Rust, as one static
# library (scripts/voice). Rust is downloaded into a cache, nothing is installed system-wide.
set -euo pipefail
cd "$(dirname "$0")/.."
TINYASR_COMMIT=82df8aaa266baacd80f54f80459028dd24e55b31
POKKA_COMMIT=2a3e42b859165804536a8299b20c634f89fbf79a
RUST_VERSION=1.98.0
CACHE="$HOME/Library/Caches/kelp-build"
mkdir -p "$CACHE/voice"
export RUSTUP_HOME="$CACHE/rustup" CARGO_HOME="$CACHE/cargo" MACOSX_DEPLOYMENT_TARGET=14.0
if [ ! -x "$CARGO_HOME/bin/rustup" ]; then
  T=$(mktemp -d)
  curl -sSfL "https://static.rust-lang.org/rustup/dist/$(uname -m | sed 's/arm64/aarch64/')-apple-darwin/rustup-init" -o "$T/rustup-init"
  chmod +x "$T/rustup-init"
  "$T/rustup-init" -y --quiet --no-modify-path --profile minimal --default-toolchain none; rm -rf "$T"
fi
"$CARGO_HOME/bin/rustup" toolchain install "$RUST_VERSION" --profile minimal --target aarch64-apple-darwin,x86_64-apple-darwin >/dev/null 2>&1
# Their sources at one commit: TinyASR's repository holds its models too, over a gigabyte.
take() {   # name, repository, commit, folders
  local src="$CACHE/voice/$1"
  [ -d "$src/.git" ] || { git init -q "$src"; git -C "$src" remote add origin "https://github.com/$2"; }
  git -C "$src" sparse-checkout set "${@:4}"
  git -C "$src" fetch -q --depth 1 --filter=blob:none origin "$3"
  git -C "$src" checkout -q --force "$3"
}
take tinyasr dkaraush/tinyasr "$TINYASR_COMMIT" src include
take pokka bgub/pokka "$POKKA_COMMIT" rust   # all of its workspace, which cargo reads
# This crate is beside them, so that its paths to them hold, and is a workspace of its own.
rm -rf "$CACHE/voice/kelp-voice"; cp -R scripts/voice "$CACHE/voice/kelp-voice"
for a in aarch64 x86_64; do
  (cd "$CACHE/voice/kelp-voice" && CARGO_TARGET_DIR="$CACHE/voice/target" \
    "$CARGO_HOME/bin/cargo" "+$RUST_VERSION" build --release --locked --target $a-apple-darwin)
done
OUT=Vendor/KelpVoice.xcframework; T=$(mktemp -d)
lipo -create "$CACHE"/voice/target/{aarch64,x86_64}-apple-darwin/release/libkelpvoice.a -output "$T/libkelpvoice.a"
mkdir -p "$T/Headers/KelpVoice" Vendor   # in a folder of its own: GhosttyKit's module map is at the top
cp scripts/voice/include/* "$CACHE/voice/tinyasr/include/tinyasr.h" "$T/Headers/KelpVoice/"
rm -rf "$OUT"
xcodebuild -create-xcframework -library "$T/libkelpvoice.a" -headers "$T/Headers" -output "$OUT" >/dev/null
rm -rf "$T"
# For the app's credits (scripts/bundle.sh).
{ print "TinyASR (github.com/dkaraush/tinyasr)\n"; cat "$CACHE/voice/tinyasr/LICENSE"
  print "\n\nPokka (github.com/bgub/pokka)\n"; cat "$CACHE/voice/pokka/LICENSE"
  # Whose voices it speaks with, and whose dictionaries tell it how words are said.
  for f in docs/voice-attribution.md pokka/frontend/assets/{LICENSES.md,READINGS-LICENSES.txt}; do
    print "\n"; git -C "$CACHE/voice/pokka" show "$POKKA_COMMIT:$f"
  done; } > "$OUT/LICENSE"
cat scripts/build-voice.sh scripts/voice/**/*(.) | shasum | cut -c1-40 > "$OUT/kelp-stamp"
echo "built $OUT (tinyasr $TINYASR_COMMIT, pokka $POKKA_COMMIT)"

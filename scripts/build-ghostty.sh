#!/bin/zsh
# Build libghostty (GhosttyKit.xcframework) into Vendor/ — the terminal backend from the plan.
# Needs zig 0.17 (Ghostty checks major.minor); it is downloaded into a cache, nothing is installed system-wide.
set -euo pipefail
cd "$(dirname "$0")/.."
GHOSTTY_COMMIT=${GHOSTTY_COMMIT:-415fd12c8c5161a2c0d08650a6e4b34f330e47f3}
ZIG_VERSION=0.17.1
CACHE="$HOME/Library/Caches/kelp-build"
ARCH=$(uname -m | sed 's/arm64/aarch64/')
ZIG="$CACHE/zig-$ARCH-macos-$ZIG_VERSION/zig"
mkdir -p "$CACHE"
if [ ! -x "$ZIG" ]; then
  curl -sSfL "https://ziglang.org/download/$ZIG_VERSION/zig-$ARCH-macos-$ZIG_VERSION.tar.xz" | tar xJ -C "$CACHE"
fi
SRC="$CACHE/ghostty"
if [ ! -d "$SRC/.git" ]; then git clone -q https://github.com/ghostty-org/ghostty "$SRC"; fi
git -C "$SRC" fetch -q --depth 1 origin "$GHOSTTY_COMMIT" 2>/dev/null || git -C "$SRC" fetch -q origin
git -C "$SRC" checkout -q "$GHOSTTY_COMMIT"
git -C "$SRC" reset -q --hard   # a patch from a run before is taken back first
# Kelp's own changes to Ghostty, each a patch: scripts/ghostty-patches/*.patch, in order.
for p in scripts/ghostty-patches/*.patch(N); do git -C "$SRC" apply "$PWD/$p"; done
(cd "$SRC" && "$ZIG" build -Demit-xcframework=true -Demit-macos-app=false -Dxcframework-target=universal -Doptimize=ReleaseFast)
rm -rf Vendor/GhosttyKit.xcframework; mkdir -p Vendor   # a fresh clone has no Vendor/ (gitignored)
cp -R "$SRC/macos/GhosttyKit.xcframework" Vendor/
cp "$SRC/LICENSE" Vendor/GhosttyKit.xcframework/   # for the app's credits (scripts/bundle.sh)
# A plain header, not an umbrella: GhosttyVt's headers land in the same include folder, and an umbrella warns of each.
for h in Vendor/GhosttyKit.xcframework/*/Headers; do sed "s/umbrella header/header/" "$SRC/include/module.modulemap" > "$h/module.modulemap"; done
# libghostty-vt from the same checkout: the terminal without a window, for the daemon (kelp terminal read --screen).
(cd "$SRC" && "$ZIG" build -Demit-lib-vt=true -Demit-xcframework=true -Doptimize=ReleaseFast)
rm -rf Vendor/GhosttyVt.xcframework
cp -R "$SRC/zig-out/lib/ghostty-vt.xcframework" Vendor/GhosttyVt.xcframework
cp "$SRC/LICENSE" Vendor/GhosttyVt.xcframework/
for h in Vendor/GhosttyVt.xcframework/*/Headers; do   # in a folder of its own: GhosttyKit's module map is at the top
  mkdir "$h/GhosttyVt"; sed 's|"ghostty/vt.h"|"../ghostty/vt.h"|' "$h/module.modulemap" > "$h/GhosttyVt/module.modulemap"
  rm "$h/module.modulemap"
done
# Modules precompiled from the old headers fail every build after this one ("has been modified since the module
# file was built"): the build folders drop them.
find .build/ /tmp/kelp-build/ -name "Ghostty*.pcm" -delete 2>/dev/null || true
# What it was built from (this script and the patches): bundle.sh builds it again when that changes.
cat scripts/build-ghostty.sh scripts/ghostty-patches/*.patch(N) | shasum | cut -c1-40 > Vendor/GhosttyKit.xcframework/kelp-stamp
echo "built Vendor/GhosttyKit.xcframework and Vendor/GhosttyVt.xcframework (ghostty $GHOSTTY_COMMIT)"

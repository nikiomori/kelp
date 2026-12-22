#!/bin/zsh
# The app icon, modelled and lit in 3D: two kelp blades bent into { } around a glowing cursor. Path-traces it on the GPU
# (scripts/icon/braces.metal, about five minutes), then scripts/icon/build.py makes from that one render
# Resources/AppIcon(Dev).icon and .icns (Dev's: `make dev`), docs/kelp-logo.png and the phone page's icons.
# Needs Python with numpy and Pillow.
#   scripts/icon.sh              everything, and the DMG's background
#   scripts/icon.sh AppIconDev   only that icon
#   KELP_ICON_RENDER=<file>      keeps the render there, and reuses it if it's there: a change of color takes seconds
# Resources/DMGBackground.svg → Resources/DMGBackground.tiff (1x + 2x), rendered with Chrome (headless).
set -euo pipefail
cd "$(dirname "$0")/.."
T=$(mktemp -d)
RENDER=${KELP_ICON_RENDER:-$T/icon.raw}
if [ ! -f "$RENDER" ]; then
  swiftc -O scripts/icon/render.swift -o "$T/render"
  "$T/render" scripts/icon/braces.metal "$RENDER" 1280 200
fi
python3 scripts/icon/build.py "$RENDER" "$@"
[ $# -eq 0 ] || exit 0
CHROME="/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
for x in 1 2; do
  "$CHROME" --headless=new --disable-gpu --hide-scrollbars --force-device-scale-factor=$x --window-size=660,400 \
    --screenshot="$T/bg$x.png" "file://$PWD/Resources/DMGBackground.svg" 2>/dev/null
done
tiffutil -cathidpicheck "$T/bg1.png" "$T/bg2.png" -out Resources/DMGBackground.tiff   # LZW, a Retina pair
echo "wrote Resources/DMGBackground.tiff"

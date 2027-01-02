#!/bin/zsh
# Build dist/Kelp.app (+ DMG). One command:  scripts/bundle.sh   (or `make release`)
#   scripts/bundle.sh beta   (`make beta`): Kelp Beta, a build of main to try ahead of a release, in dist/beta (+ DMG)
#   scripts/bundle.sh dev    (`make dev`): Kelp Dev, a debug build for this Mac in "dist/dev/Kelp Dev.app", signed ad hoc,
#                            then opens it
# Beta and Dev are apps of their own beside Kelp: their id (so defaults, notifications, Login Items entry), name, icon
# and home (~/.kelp-<channel>: KelpHome, read by Paths.root), which starts as a copy of Kelp's (HomeSeed); kelp:// links
# stay Kelp's.
# Signing/notarization are opt-in via env:
#   SIGN_ID="Developer ID Application: Name (TEAM)"   sign app + dmg
#   NOTARY_PROFILE=kelp                               notarytool keychain profile (xcrun notarytool store-credentials)
set -euo pipefail
cd "$(dirname "$0")/.."
CH=${1:-}   # the channel: stable (none), beta or dev
CONFIG=${CONFIG:-release}; ARCHS=(--arch arm64 --arch x86_64)
# No dSYMs: nothing keeps them, and dsymutil warned about every object of CodeEditLanguages (its debug map names its
# maker's Mac). Dev keeps its debug info, for the debugger.
DEBUG_INFO=(-debug-info-format none); NAME=Kelp; APP=dist/Kelp.app; DMG=dist/Kelp.dmg
case $CH in
  "") ;;
  beta) NAME="Kelp Beta"; APP="dist/beta/$NAME.app"; DMG=dist/beta/Kelp-Beta.dmg
    # What's built is what's committed: the commit it names (KelpCommit) is what it ships.
    [ -z "$(git status --porcelain -- Sources Resources Package.swift Package.resolved)" ] ||
      { echo "uncommitted changes in Sources, Resources or Package.*: they'd ship in Kelp Beta. Commit them first."; exit 1; } ;;
  dev) CONFIG=debug; ARCHS=(); DEBUG_INFO=(); NAME="Kelp Dev"; APP="dist/dev/$NAME.app" ;;
  *) echo "usage: scripts/bundle.sh [beta|dev]"; exit 1 ;;
esac
# Replacing a running app's files can crash it; its daemon (and agents) may keep running.
if pgrep -qf "$PWD/$APP/Contents/MacOS/KelpApp\$"; then echo "Quit $NAME first: ⌘Q"; exit 1; fi
# Finder names disks: with another of this name mounted, the DMG's window layout below would go to that one.
if [ "$CH" != dev ] && [ -d "/Volumes/$NAME" ]; then echo "Eject the $NAME disk first: hdiutil detach '/Volumes/$NAME'"; exit 1; fi
# The terminal renders with libghostty (universal static lib, built once into Vendor/).
# Built again when scripts/build-ghostty.sh or a patch of Ghostty's changed since (its kelp-stamp says from what).
stamp=$(cat scripts/build-ghostty.sh scripts/ghostty-patches/*.patch(N) | shasum | cut -c1-40)
[ "$(cat Vendor/GhosttyKit.xcframework/kelp-stamp 2>/dev/null)" = "$stamp" ] || scripts/build-ghostty.sh
# So is what it hears and speaks with.
stamp=$(cat scripts/build-voice.sh scripts/voice/**/*(.) | shasum | cut -c1-40)
[ "$(cat Vendor/KelpVoice.xcframework/kelp-stamp 2>/dev/null)" = "$stamp" ] || scripts/build-voice.sh
# The programs in the bundle and no more: what the tests share (AppTestKit) reads modules as only a debug build lets it.
export KELP_BUILD="KelpApp kelp kelpd KelpResume KelpVM KelpGuest"
# SWIFT_FLAGS: more for swift build (CI: --build-system swiftbuild).
swift build -c "$CONFIG" "${ARCHS[@]}" "${DEBUG_INFO[@]}" ${=SWIFT_FLAGS:-}
BIN=$(swift build -c "$CONFIG" "${ARCHS[@]}" "${DEBUG_INFO[@]}" ${=SWIFT_FLAGS:-} --show-bin-path)
rm -rf "$APP"; [ "$CH" = dev ] || rm -f "$DMG"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/KelpApp" "$APP/Contents/MacOS/KelpApp"
# -p: kelpd keeps its build time, which the app compares with the running daemon's; an update that didn't rebuild
# the daemon then doesn't offer to restart it (that ends the running agents). Signing below puts the time back.
cp -p "$BIN/kelpd" "$BIN/kelp" "$BIN/kelp-resume" "$APP/Contents/MacOS/"
# kelp-vm is an app of its own: a macOS machine's screen is its window, which needs its own name in the Dock and ⌘Tab (as a
# bare binary inside Kelp.app it would be a second "Kelp"). KelpGuest, copied into macOS machines, sits beside it.
VM="$APP/Contents/Helpers/Kelp Machine.app"; mkdir -p "$VM/Contents/MacOS"
cp -p "$BIN/kelp-vm" "$BIN/KelpGuest" "$VM/Contents/MacOS/"; cp Resources/KelpMachine.plist "$VM/Contents/Info.plist"
# Kelp and Kelp Beta ship without local symbols (strip -x): 97 of the bundle's 477 MB, which no dSYM needs, since none
# is kept. A crash log still names the functions other code calls. Dev keeps them for the debugger. Stripping breaks
# the linker's ad hoc signature, which an unsigned build runs with, so each is signed ad hoc again (SIGN_ID's signing
# below replaces it); kelpd's time is put back, as after signing. All are stripped before any is signed, and signed
# inside out: codesign checks the other programs in a MacOS folder, and kelp-vm signed before KelpGuest failed.
if [ "$CH" != dev ]; then
  M="$APP/Contents/MacOS" G="$VM/Contents/MacOS"
  for f in "$M/"{KelpApp,kelpd,kelp,kelp-resume} "$G/"{kelp-vm,KelpGuest}; do strip -x "$f" 2>/dev/null || true; done
  for f in "$G/"{KelpGuest,kelp-vm} "$M/"{kelpd,kelp,kelp-resume,KelpApp}; do codesign --force --sign - "$f"; done
  touch -r "$BIN/kelpd" "$APP/Contents/MacOS/kelpd"
fi
cp Resources/Info.plist "$APP/Contents/Info.plist"; P=(/usr/libexec/PlistBuddy "$APP/Contents/Info.plist")
LA="$APP/Contents/Library/LaunchAgents"; mkdir -p "$LA"; cp Resources/dev.kelp.kelpd.plist "$LA/"   # BackgroundItem
if [ -n "$CH" ]; then
  "${P[@]}" -c "Set :CFBundleIdentifier dev.kelp.app.$CH" -c "Set :CFBundleName $NAME" -c "Set :CFBundleDisplayName $NAME" \
    -c "Add :KelpHome string .kelp-$CH" -c "Delete :CFBundleURLTypes:0"
  mv "$LA/dev.kelp.kelpd.plist" "$LA/dev.kelp.kelpd.$CH.plist"   # BackgroundItem.label follows the bundle id
  /usr/libexec/PlistBuddy -c "Set :Label dev.kelp.kelpd.$CH" "$LA/dev.kelp.kelpd.$CH.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier dev.kelp.app.$CH.machine" "$VM/Contents/Info.plist"
fi
if [ -z "$CH" ]; then
  # The Dock's plug-in, which keeps the icon chosen in Settings while Kelp is closed. Beta and Dev have no such choice.
  # SwiftPM makes no loadable bundles, so swiftc links it here from the target's one file.
  TILE="$APP/Contents/PlugIns/KelpDockTile.plugin"; mkdir -p "$TILE/Contents/MacOS"
  cp Resources/KelpDockTile.plist "$TILE/Contents/Info.plist"
  T=$(mktemp -d)
  for a in arm64 x86_64; do
    xcrun swiftc -O -target $a-apple-macos14.0 -module-name KelpDockTile -emit-library -Xlinker -bundle \
      Sources/KelpDockTile/DockTilePlugIn.swift -o "$T/$a"
  done
  lipo -create "$T/arm64" "$T/x86_64" -output "$TILE/Contents/MacOS/KelpDockTile"; rm -rf "$T"
  strip -x "$TILE/Contents/MacOS/KelpDockTile"; codesign --force --sign - "$TILE"
else
  "${P[@]}" -c "Delete :NSDockTilePlugIn"
fi
[ "$CH" != dev ] || "${P[@]}" -c "Delete :SUFeedURL"   # updated by `make dev`
if [ "$CH" = beta ]; then
  # Its own feed and update key (login keychain, account kelp-beta).
  # Numbered by main's commits (Sparkle compares CFBundleVersion), named by the next minor version and the day (UTC);
  # KelpCommit: the commit built, which scripts/publish-beta.sh tags.
  V=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
  "${P[@]}" -c "Set :SUFeedURL https://github.com/nikiomori/kelp/releases/download/beta/appcast.xml" \
    -c "Set :SUPublicEDKey $(<Resources/BetaUpdateKey.pub)" \
    -c "Set :CFBundleVersion $(git rev-list --count HEAD)" -c "Add :KelpCommit string $(git rev-parse HEAD)" \
    -c "Set :CFBundleShortVersionString ${V%%.*}.$(( ${${V#*.}%%.*} + 1 )).0-beta.$(date -u +%Y%m%d)"
fi
ICON=Resources/AppIcon${CH:+Dev}.icns   # scripts/icon.sh; Beta and Dev share the blueprint
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
# macOS 26 draws an icon in the style chosen in System Settings › Appearance (Default, Dark, Clear, Tinted) only from
# Assets.car (CFBundleIconName): actool compiles it from Resources/AppIcon.icon, the same drawing in layers
# (scripts/icon/build.py); Beta and Dev's from AppIconDev.icon. actool's own AppIcon.icns stops at 256 px, so the
# bundle keeps ours, which macOS 14 and 15 draw. actool names the icon after its file, hence the copy.
T=$(mktemp -d); cp -R "${ICON%.icns}.icon" "$T/AppIcon.icon"
xcrun actool "$T/AppIcon.icon" --compile "$T" --platform macosx --minimum-deployment-target 14.0 \
  --app-icon AppIcon --output-partial-info-plist "$T/partial.plist" >"$T/log" 2>&1 && [ -f "$T/Assets.car" ] ||
  { cat "$T/log"; echo "actool could not compile ${ICON%.icns}.icon: Kelp needs Xcode 26 or later"; exit 1; }
cp "$T/Assets.car" "$APP/Contents/Resources/"; rm -rf "$T"
[ -d "$BIN/Sparkle.framework" ] && cp -R "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/" || true
for b in "$BIN"/*.bundle(N); do cp -R "$b" "$APP/Contents/Resources/"; done
scripts/strings.sh install "$APP/Contents/Resources"   # English, Russian, German, Spanish, Japanese, Chinese
# The About panel shows Credits.html: the licenses of the code shipped inside, which they ask every copy to carry.
{ print '<pre style="font: 10px Menlo; white-space: pre-wrap">'
  for d in Vendor/GhosttyKit.xcframework Vendor/KelpVoice.xcframework Sources/KelpKit/Resources/AgentLogos .build/checkouts/${^${(f)"$(sed -nE 's|.*"location" : ".*/([^/]+)".*|\1|p' Package.resolved)"}%.git}; do
    for f in $d/LICENSE*(N[1]); do print "<b>${d:t:r}</b>"; sed 's/&/\&amp;/g; s/</\&lt;/g' "$f"; print; done
  done; print '</pre>'; } > "$APP/Contents/Resources/Credits.html"
if [ -n "${SIGN_ID:-}" ]; then
  SIGN=(codesign --force --options runtime --timestamp --sign "$SIGN_ID")
  # Sparkle ships its helpers ad-hoc signed; notarization needs every nested binary signed by us, inside out.
  SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  if [ -d "$SP" ]; then
    "${SIGN[@]}" "$SP/XPCServices/Installer.xpc"
    "${SIGN[@]}" --preserve-metadata=entitlements "$SP/XPCServices/Downloader.xpc"
    "${SIGN[@]}" "$SP/Autoupdate"
    "${SIGN[@]}" "$SP/Updater.app"
    "${SIGN[@]}" "$APP/Contents/Frameworks/Sparkle.framework"
  fi
  "${SIGN[@]}" --entitlements Resources/Kelpd.entitlements "$APP/Contents/MacOS/kelpd"; touch -r "$BIN/kelpd" "$APP/Contents/MacOS/kelpd"
  "${SIGN[@]}" "$APP/Contents/MacOS/kelp"; "${SIGN[@]}" "$APP/Contents/MacOS/kelp-resume"
  "${SIGN[@]}" "$VM/Contents/MacOS/KelpGuest"
  [ -n "$CH" ] || "${SIGN[@]}" "$TILE"
  "${SIGN[@]}" --entitlements Resources/KelpVM.entitlements "$VM"
  codesign --force --options runtime --timestamp --entitlements Resources/Kelp.entitlements --sign "$SIGN_ID" "$APP"
fi
if [ "$CH" = dev ]; then
  # Ad hoc, inside out; no entitlements, as a debug build runs from Xcode, but for kelp-vm's: without it no machine starts.
  codesign --force --sign - "$VM/Contents/MacOS/KelpGuest"
  codesign --force --sign - --entitlements Resources/KelpVM.entitlements "$VM"
  for f in "$APP/Contents/MacOS/"{kelpd,kelp,kelp-resume} "$APP"; do codesign --force --sign - "$f"; done
  touch -r "$BIN/kelpd" "$APP/Contents/MacOS/kelpd"
  open "$APP"; echo "built $APP"; exit 0
fi
STAGE=$(mktemp -d); cp -Rp "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
# The window the DMG opens in: its background (Resources/DMGBackground.svg: scripts/icon.sh), where the icons stand, the
# disk's icon. Finder lays it out in a writable copy and keeps it in the disk's .DS_Store.
mkdir "$STAGE/.background"; cp Resources/DMGBackground.tiff "$STAGE/.background/background.tiff"
cp "$ICON" "$STAGE/.VolumeIcon.icns"
hdiutil create -quiet -volname "$NAME" -srcfolder "$STAGE" -ov -format UDRW "$STAGE.dmg"
MNT=$(hdiutil attach -readwrite -noverify -noautoopen "$STAGE.dmg" 2>/dev/null | sed -n 's|.*\(/Volumes/.*\)|\1|p')
SetFile -a C "$MNT"
osascript - "$MNT" "$NAME.app" <<'EOF'
on run {mnt, appName}
  tell application "Finder"
    set d to folder (POSIX file mnt as alias)
    repeat 50 times -- Finder learns of a just-attached disk a moment later: "Can't get disk" (-1728) until then
      try
        open d
        exit repeat
      end try
      delay 0.2
    end repeat
    set w to container window of d
    set current view of w to icon view
    set toolbar visible of w to false
    set statusbar visible of w to false
    set pathbar visible of w to false
    set bounds of w to {200, 120, 860, 548} -- 660 × 400 under the title bar
    set o to icon view options of w
    set arrangement of o to not arranged
    set icon size of o to 128
    set text size of o to 13
    set background picture of o to file ".background:background.tiff" of d
    set position of item appName of d to {165, 170}
    set position of item "Applications" of d to {495, 170}
    repeat with f in {".background", ".VolumeIcon.icns", ".fseventsd"} -- out of sight where hidden files show
      try
        set position of item f of d to {165, 900}
      end try
    end repeat
    close w
  end tell
end run
EOF
for _ in {1..50}; do [ -f "$MNT/.DS_Store" ] && break; sleep 0.2; done   # Finder writes it after the window closes
rm -rf "$MNT/.fseventsd"; sync
# Finder (or Spotlight) holds a disk whose window just closed a moment longer: "Resource busy" (16) until it lets go.
for i in {1..10}; do hdiutil detach -quiet "$MNT" && break; (( i == 10 )) && hdiutil detach -force "$MNT"; sleep 1; done
hdiutil convert -quiet "$STAGE.dmg" -format UDZO -ov -o "$DMG"
rm -rf "$STAGE" "$STAGE.dmg"
if [ -n "${SIGN_ID:-}" ]; then
  codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    OUT=$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)
    ID=$(print -r -- "$OUT" | plutil -extract id raw -o - -)
    STATUS=$(print -r -- "$OUT" | plutil -extract status raw -o - -)
    echo "notarization $ID: $STATUS"
    if [ "$STATUS" != "Accepted" ]; then
      xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE"   # Apple's reasons, per file
      exit 1
    fi
    xcrun stapler staple "$DMG"
    spctl -a -t open --context context:primary-signature -v "$DMG"
  fi
fi
echo "built $DMG"

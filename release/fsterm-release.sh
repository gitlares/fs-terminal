#!/bin/bash
# release/fsterm-release.sh VERSION BUILD [--publish]
#
# FS Terminal release: build, sign (Developer ID + hardened runtime), notarize when it can,
# package (dmg for the first install, zip for Sparkle), sign the zip for Sparkle (EdDSA key in
# the login keychain, made once with Sparkle's generate_keys) and add it to appcast.xml at the
# repo root. With --publish it also creates the GitHub release (pre-release while VERSION says
# beta) and uploads the files; appcast.xml still has to be committed and pushed, which is what
# makes running apps see the update.
#
#   VERSION  what people read, e.g. 0.1.0-beta
#   BUILD    an integer that only grows: Sparkle compares it (CFBundleVersion)
#
# Env:
#   FSTERM_SIGN_IDENTITY   codesigning identity SHA-1 (default: the working Developer ID below)
#   FSTERM_NOTARY_PROFILE  notarytool keychain profile; unset or failing => not notarized
#                          (Sparkle updates still install; a first download needs "Open Anyway")
#   SPARKLE_PUBLIC_KEY     default: generate_keys -p
set -euo pipefail
export PATH="/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin"

VERSION="${1:?usage: release/fsterm-release.sh VERSION BUILD [--publish]}"
BUILD="${2:?usage: release/fsterm-release.sh VERSION BUILD [--publish]}"
PUBLISH="${3:-}"
[[ "$BUILD" =~ ^[0-9]+$ ]] || { echo "error: BUILD must be an integer" >&2; exit 1; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO="gitlares/fs-terminal"
SPARKLE_BIN="$ROOT/App/.build/artifacts/sparkle/Sparkle/bin"
OUT="$ROOT/release/out/$VERSION"
APP_NAME="FS Terminal.app"
ZIP="FS-Terminal-$VERSION.zip"
DMG="FS-Terminal-$VERSION.dmg"
TAG="v$VERSION"

# The Developer ID that works (668FAA…, keychain fs-pdf-compressor-signing-v2). Another cert with the
# same name (811E2B…) is broken, so the identity goes by its SHA-1, never by name.
IDENTITY="${FSTERM_SIGN_IDENTITY:-668FAAE011C2A8FF28C2C6685BDC95EBE126E2AC}"
[ -n "$IDENTITY" ] || { echo "error: no Developer ID Application identity" >&2; exit 1; }
PUBKEY="${SPARKLE_PUBLIC_KEY:-$("$SPARKLE_BIN/generate_keys" -p)}"

echo "==> Build $VERSION ($BUILD)"
(cd "$ROOT/App" && FSTERM_VERSION="$VERSION" FSTERM_BUILD="$BUILD" SPARKLE_PUBLIC_KEY="$PUBKEY" scripts/bundle.sh release)

rm -rf "$OUT"; mkdir -p "$OUT"
APP="$OUT/$APP_NAME"
ditto "$ROOT/App/build/$APP_NAME" "$APP"

echo "==> Sign with $IDENTITY"
sign() { codesign --force --options runtime --timestamp --sign "$IDENTITY" "$@"; }
SPK="$APP/Contents/Frameworks/Sparkle.framework"
sign "$SPK/Versions/B/Autoupdate"
sign "$SPK/Versions/B/Updater.app"
sign "$SPK"
sign "$APP/Contents/Resources/bin/lmux-hook"
sign "$APP/Contents/Resources/bin/lmux"
sign "$APP/Contents/MacOS/ghostty"   # the ssh stand-in script: nested code is signed before the app
sign --entitlements "$ROOT/release/entitlements.plist" "$APP"
codesign --verify --deep --strict "$APP"

NOTARIZED=0
if [ -n "${FSTERM_NOTARY_PROFILE:-}" ]; then
  echo "==> Notarize"
  ditto -c -k --keepParent "$APP" "$OUT/.notarize.zip"
  if xcrun notarytool submit "$OUT/.notarize.zip" --keychain-profile "$FSTERM_NOTARY_PROFILE" --wait; then
    xcrun stapler staple "$APP" && NOTARIZED=1
  else
    echo "warning: notarization failed; continuing without it" >&2
  fi
  rm -f "$OUT/.notarize.zip"
fi

echo "==> Package"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$OUT/$ZIP"
STAGE="$OUT/.dmg"; mkdir -p "$STAGE"
ditto "$APP" "$STAGE/$APP_NAME"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "FS Terminal" -srcfolder "$STAGE" -ov -format UDZO "$OUT/$DMG" >/dev/null
rm -rf "$STAGE"
codesign --force --timestamp --sign "$IDENTITY" "$OUT/$DMG"
if [ "$NOTARIZED" = 1 ]; then
  xcrun notarytool submit "$OUT/$DMG" --keychain-profile "$FSTERM_NOTARY_PROFILE" --wait && xcrun stapler staple "$OUT/$DMG" || true
fi

echo "==> Sparkle signature and appcast"
SIG="$("$SPARKLE_BIN/sign_update" "$OUT/$ZIP")"   # sparkle:edSignature="…" length="…"
URL="https://github.com/$REPO/releases/download/$TAG/$ZIP"
MINOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$APP/Contents/Info.plist" 2>/dev/null || echo 14.0)"
python3 - "$ROOT/appcast.xml" "$VERSION" "$BUILD" "$URL" "$SIG" "$MINOS" "$REPO" "$TAG" <<'PY'
import sys, os, email.utils
path, version, build, url, sig, minos, repo, tag = sys.argv[1:]
item = f'''    <item>
      <title>FS Terminal {version}</title>
      <pubDate>{email.utils.formatdate(usegmt=True)}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{minos}</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/{repo}/releases/tag/{tag}</sparkle:releaseNotesLink>
      <enclosure url="{url}" {sig} type="application/octet-stream"/>
    </item>
'''
head = '''<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>FS Terminal</title>
    <link>https://github.com/''' + repo + '''</link>
'''
tail = '''  </channel>
</rss>
'''
body = ''
if os.path.exists(path):
    s = open(path).read()
    start = s.find('    <item>')
    end = s.rfind('  </channel>')
    if start != -1 and end != -1:
        body = s[start:end]
        if f'<sparkle:version>{build}</sparkle:version>' in body:
            sys.exit(f'error: build {build} is already in appcast.xml')
open(path, 'w').write(head + item + body + tail)
PY

echo "==> Files in $OUT"
ls -la "$OUT"
[ "$NOTARIZED" = 1 ] || echo "note: not notarized (a first download needs System Settings → Privacy & Security → Open Anyway)"

if [ "$PUBLISH" = "--publish" ]; then
  echo "==> GitHub release $TAG"
  PRE=(); [[ "$VERSION" == *beta* || "$VERSION" == *alpha* ]] && PRE=(--prerelease)
  NOTES="$ROOT/release/notes-$VERSION.md"
  NOTE_ARGS=(--generate-notes); [ -f "$NOTES" ] && NOTE_ARGS=(--notes-file "$NOTES")
  gh release create "$TAG" --repo "$REPO" --title "FS Terminal $VERSION" ${PRE[@]+"${PRE[@]}"} \
    "${NOTE_ARGS[@]}" "$OUT/$DMG" "$OUT/$ZIP"
  echo "Now commit and push appcast.xml: that is what running apps check."
fi

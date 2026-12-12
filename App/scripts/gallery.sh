#!/bin/bash
# Capture the real native mosaic using fictional, offline terminal fixtures.
set -eu
cd "$(dirname "$0")/.."
OUT="$PWD/.build/gallery"
mkdir -p "$OUT"
source scripts/swift-sdk.sh
swift build --product lmux-apptest
T=$(mktemp -d /tmp/atlas.XXXXXX)
trap 'rm -rf "$T"' EXIT
source scripts/isolated-shell.sh
lmux_isolated_shell "$T/shell"
mkdir -p "$T/state" "$T/Preview.app/Contents/MacOS" "$T/Preview.app/Contents/Resources"
cp .build/debug/lmux-apptest "$T/Preview.app/Contents/MacOS/lmux-apptest"
cp -R Resources/AgentLogos "$T/Preview.app/Contents/Resources/"
export LMUX_HEADLESS=1 LMUX_STATE_DIR="$T/state" LMUX_BIN_DIR="$PWD/build/FS Terminal.app/Contents/Resources/bin" LMUX_FONTS_DIR="$PWD/Resources/Fonts" GHOSTTY_RESOURCES_DIR="$PWD/build/test-resources/ghostty" LMUX_CONFIG_FILE="$T/config" LMUX_CMUX_HOME="$T/cmux" CLAUDE_CONFIG_DIR="$T/claude" CODEX_HOME="$T/codex" LMUX_PANE_COMMAND=/bin/cat
"$T/Preview.app/Contents/MacOS/lmux-apptest" --gallery "$OUT"

# Two crisp stills, a silent web clip and the GitHub-compatible demo.
cd "$OUT"
DEST="$PWD/../../../docs"
cp atlas-dark.png atlas-light.png usage-dark.png usage-light.png "$DEST/"
hold() { printf "file '%s.png'\nduration %s\n" "$1" "$2"; }
{
  hold atlas-dark 1.6
  for i in 0 1 2; do
    hold "step$i-start" 0.44
    for j in {1..9}; do hold "step$i-$j" 0.08; done
    hold "step$i-10" 0.48
    hold "step$i-end" 1.68
  done
  hold reset 1.2
  hold usage-dark 3
  echo "file 'usage-dark.png'"
} >frames.txt
ffmpeg -loglevel error -y -f concat -safe 1 -i frames.txt -vf 'fps=25' \
    -an -c:v libx264 -pix_fmt yuv420p -crf 16 -movflags +faststart "$DEST/mosaic.mp4"
ffmpeg -loglevel error -y -f concat -safe 1 -i frames.txt \
    -filter_complex 'scale=1220:-1:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse=dither=none:diff_mode=rectangle' \
    -fps_mode vfr -loop -1 "$DEST/mosaic.gif"

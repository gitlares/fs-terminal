#!/bin/bash
# Headless test in a temporary app bundle. No actual agent, global config or user shell.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/swift-sdk.sh
swift build --product lmux-apptest
T="$(mktemp -d /tmp/fs-check.XXXXXX)"
trap 'rm -rf "$T"' EXIT
source scripts/isolated-shell.sh
lmux_isolated_shell "$T/shell"
C="$T/Check.app/Contents"
mkdir -p "$T/state" "$C/MacOS" "$C/Resources"
cp .build/debug/lmux-apptest "$C/MacOS/"
cp -R Resources/ProjectConfiguration Resources/AgentLogos "$C/Resources/"
export LMUX_HEADLESS=1 LMUX_STATE_DIR="$T/state" LMUX_FONTS_DIR="$PWD/Resources/Fonts" LMUX_CONFIG_FILE="$T/config"
export LMUX_CMUX_HOME="$T/cmux" CLAUDE_CONFIG_DIR="$T/claude" CODEX_HOME="$T/codex" LMUX_PANE_COMMAND=/bin/cat
export GHOSTTY_RESOURCES_DIR="$PWD/build/test-resources/ghostty"
if [ -d .build/config-tools/node_modules ] && [ -z "${FS_TEST_INSTALL:-}" ]; then
  mkdir -p "$T/state/rulesync-47-8-v1"
  ln -s "$PWD/.build/config-tools/node_modules" "$T/state/rulesync-47-8-v1/node_modules"
  touch "$T/state/rulesync-47-8-v1/ready"
fi
"$C/MacOS/lmux-apptest" --project-configuration

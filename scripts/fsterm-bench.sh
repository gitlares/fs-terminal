#!/bin/bash
# FS Terminal: one resource measurement of an app bundle (lmux or FS Terminal), headless, in a
# temp state dir with isolated pane shells. Prints one JSON line.
#   scripts/fsterm-bench.sh APP WORKSPACES [PROJECTS] [BROWSER_URL]
#     WORKSPACES  N workspaces of one pane each
#     PROJECTS    1: group them into N projects (FS Terminal only; lmux ignores the key)
#     BROWSER_URL open an agent browser on it after startup, measure, close it, measure again
# RSS counts the app plus the WebKit processes that appeared after launch (WebContent,
# Networking, GPU): those are the browser's real cost. CPU is the app's cputime over 20 s idle.
set -euo pipefail
APP="$(cd "$1" && pwd)"; N="${2:-1}"; PROJ="${3:-0}"; URL="${4:-}"
BIN="$APP/Contents/MacOS/$(ls "$APP/Contents/MacOS" | head -1)"
CLI="$APP/Contents/Resources/bin/lmux"
STATE="$(mktemp -d /tmp/fsb.XXXXXX)"
source "$(cd "$(dirname "$0")/.." && pwd)/App/scripts/isolated-shell.sh"
lmux_isolated_shell "$STATE/shell"
python3 - "$STATE/layout.json" "$N" "$PROJ" "$STATE" <<'PY'
import json, sys, uuid, os
out, n, proj, state = sys.argv[1], int(sys.argv[2]), sys.argv[3] == "1", sys.argv[4]
ws, projects = [], []
for i in range(n):
    w = {"id": str(uuid.uuid4()).upper(), "accent": i % 8, "root": {"pane": {"id": str(uuid.uuid4()).upper()}}}
    if proj:
        d = os.path.join(state, "p%d" % i); os.makedirs(d, exist_ok=True)
        p = {"id": str(uuid.uuid4()), "name": "p%d" % i, "path": d, "expanded": True}
        projects.append(p); w["projectID"] = p["id"]
    ws.append(w)
json.dump({"version": 1, "workspaces": ws, "projects": projects, "selected": ws[0]["id"],
           "sidebarVisible": True, "sidebarWidth": 240}, open(out, "w"))
PY
webkit_pids() { pgrep -f 'com.apple.WebKit' 2>/dev/null | sort || true; }
BEFORE="$(webkit_pids)"
ms() { python3 -c 'import time; print(int(time.time()*1000))'; }
T0=$(ms)
LMUX_ALLOW_EXTERNAL_SEND=1 LMUX_HEADLESS=1 LMUX_STATE_DIR="$STATE" "$BIN" >/dev/null 2>&1 &
PID=$!
trap 'kill $PID 2>/dev/null || true; sleep 0.5; rm -rf "$STATE"' EXIT
export LMUX_STATE_DIR="$STATE"
until "$CLI" list >/dev/null 2>&1; do sleep 0.02; done
T1=$(ms)
rss() {  # KB: the app + WebKit processes born after launch
  local total; total=$(ps -o rss= -p "$PID" | tr -d ' ')
  for p in $(comm -13 <(echo "$BEFORE") <(webkit_pids)); do
    total=$((total + $(ps -o rss= -p "$p" 2>/dev/null | tr -d ' ' || echo 0)))
  done
  echo "$total"
}
cpu() { ps -o cputime= -p "$PID" | awk -F'[:.]' '{ print ($1*60 + $2) + ("0." $3) }'; }
sleep 10
C0=$(cpu); sleep 20; C1=$(cpu)
IDLE_CPU=$(python3 -c "print(round(($C1-$C0)/20*100, 2))")
RSS=$(rss)
OPEN_RSS=""; CLOSED_RSS=""; OPEN_CPU=""
if [ -n "$URL" ]; then
  "$CLI" browser open "$URL" >/dev/null
  sleep 8
  C0=$(cpu); sleep 20; C1=$(cpu)
  OPEN_CPU=$(python3 -c "print(round(($C1-$C0)/20*100, 2))")
  OPEN_RSS=$(rss)
  "$CLI" browser close >/dev/null
  sleep 10
  CLOSED_RSS=$(rss)
fi
echo "{\"app\":\"$(basename "$APP")\",\"workspaces\":$N,\"projects\":$PROJ,\"startup_ms\":$((T1-T0)),\"idle_cpu_pct\":$IDLE_CPU,\"rss_mb\":$((RSS/1024))${URL:+,\"browser_open_rss_mb\":$((OPEN_RSS/1024)),\"browser_open_cpu_pct\":$OPEN_CPU,\"browser_closed_rss_mb\":$((CLOSED_RSS/1024))}}"

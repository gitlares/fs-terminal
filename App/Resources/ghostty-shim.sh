#!/bin/sh
# The shell integration's `ssh` wrapper runs `$GHOSTTY_BIN_DIR/ghostty +ssh [flags] -- args`. FS Terminal
# ships no ghostty CLI, so this stands in: plain ssh, with TERM = xterm-256color for that connection only
# (servers without xterm-ghostty's terminfo break htop/nano). Nothing is written to the server.
[ "$1" = "+ssh" ] || { echo "ghostty: only +ssh is supported in FS Terminal" >&2; exit 1; }
shift
while [ $# -gt 0 ]; do
    case "$1" in --) shift; break ;; *) shift ;; esac
done
TERM=xterm-256color exec ssh "$@"

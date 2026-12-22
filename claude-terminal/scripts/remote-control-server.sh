#!/bin/bash
# Keep `claude remote-control` running: restart it when it exits.
# Usage: remote-control-server.sh <name> <spawn-mode> [remote-control flags...]

name="${1:-Home Assistant}"
spawn="${2:-same-dir}"
shift 2 2>/dev/null || shift $#

RESTART_DELAY="${RESTART_DELAY:-60}"

# Log to the pane and to the add-on log (stdout of PID 1).
log() {
    local line
    line="[remote-control] $(date '+%Y-%m-%d %H:%M:%S') $*"
    echo "$line"
    if [ -w /proc/1/fd/1 ]; then
        echo "$line" >> /proc/1/fd/1 2>/dev/null || true
    fi
}

trap 'open_shell=true' INT

while true; do
    open_shell=false

    log "Starting the Remote Control server '${name}' (${spawn})"
    # Pick up a Claude Code installed since the last start
    hash -r
    claude remote-control --name "$name" --spawn="$spawn" "$@"
    status=$?

    # A killed server can leave the terminal in raw mode.
    stty sane 2>/dev/null

    if [ "$open_shell" = false ]; then
        log "Server exited with status ${status}; restarting in ${RESTART_DELAY}s. Press Ctrl+C for a shell, e.g. to run 'claude auth login'."
        sleep "$RESTART_DELAY"
    fi
    if [ "$open_shell" = true ]; then
        echo "Type 'exit' to start the server again."
        /usr/local/bin/welcome --shell
    fi
done

#!/bin/bash
# Restart `claude remote-control` whenever it exits (it gives up after a
# longer network outage), with back-off against failures at startup.
# Usage: remote-control-server.sh <name> <spawn-mode> [remote-control flags...]

name="${1:-Home Assistant}"
spawn="${2:-same-dir}"
shift 2 2>/dev/null || shift $#

readonly MIN_DELAY=10
readonly MAX_DELAY=300
# A run this long was no startup failure: reset the back-off.
readonly LONG_RUN=300

# Log to the pane and to the add-on log (stdout of PID 1).
log() {
    local line
    line="[remote-control] $(date '+%Y-%m-%d %H:%M:%S') $*"
    echo "$line"
    if [ -w /proc/1/fd/1 ]; then
        echo "$line" >> /proc/1/fd/1 2>/dev/null || true
    fi
}

trap 'log "Stopped by Ctrl+C; reopen the panel or restart the add-on to start it again."; exit 130' INT

delay=$MIN_DELAY
while true; do
    started=$(date +%s)
    log "Starting: claude remote-control --name '${name}' --spawn=${spawn} $*"
    claude remote-control --name "$name" --spawn="$spawn" "$@"
    status=$?
    ran=$(( $(date +%s) - started ))

    if [ "$ran" -ge "$LONG_RUN" ]; then
        delay=$MIN_DELAY
    fi

    log "Server exited with status ${status} after ${ran}s; restarting in ${delay}s"
    sleep "$delay"

    delay=$(( delay * 2 ))
    if [ "$delay" -gt "$MAX_DELAY" ]; then
        delay=$MAX_DELAY
    fi
done

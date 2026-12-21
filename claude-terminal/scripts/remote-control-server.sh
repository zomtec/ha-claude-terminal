#!/bin/bash
# Keep `claude remote-control` running: restart it when it exits, and move
# it to a new Claude Code version while no session is running.
# Usage: remote-control-server.sh <name> <spawn-mode> [remote-control flags...]
# CLAUDE_AUTO_UPDATE=true enables the updates.

name="${1:-Home Assistant}"
spawn="${2:-same-dir}"
shift 2 2>/dev/null || shift $#

RESTART_DELAY="${RESTART_DELAY:-60}"
UPDATE_INTERVAL="${UPDATE_INTERVAL:-3600}"

# The pre-created session never ends, so the server would never be idle.
create=()
[ "$spawn" = "session" ] || create=(--no-create-session-in-dir)

# Log to the pane and to the add-on log (stdout of PID 1).
log() {
    local line
    line="[remote-control] $(date '+%Y-%m-%d %H:%M:%S') $*"
    echo "$line"
    if [ -w /proc/1/fd/1 ]; then
        echo "$line" >> /proc/1/fd/1 2>/dev/null || true
    fi
}

# The server is this script's only child besides the watcher ($1).
server_pid() {
    pgrep -P $$ | grep -vx "$1" | head -n 1
}

# Every session is a child process of the server; it ends idle ones itself.
is_idle() {
    [ -n "$1" ] && [ -z "$(pgrep -P "$1")" ]
}

watch_updates() {
    local pid installed self=$BASHPID
    while sleep "$UPDATE_INTERVAL"; do
        pid=$(server_pid "$self")
        is_idle "$pid" || continue
        if [ -x "$HOME/.local/bin/claude" ]; then
            timeout 600 "$HOME/.local/bin/claude" update >/dev/null 2>&1 </dev/null
        fi
        hash -r
        installed=$(readlink -f "$(type -P claude)")
        [ "$installed" != "$(readlink "/proc/$pid/exe")" ] || continue
        timeout 10 claude --version >/dev/null 2>&1 </dev/null || continue
        # A session may have started during the update.
        is_idle "$pid" || continue
        log "New Claude Code version installed; restarting the idle server"
        kill "$pid"
    done
}

trap 'open_shell=true' INT

while true; do
    open_shell=false
    watcher=""
    if [ "${CLAUDE_AUTO_UPDATE:-false}" = "true" ]; then
        watch_updates &
        watcher=$!
    fi

    log "Starting the Remote Control server '${name}' (${spawn})"
    hash -r
    claude remote-control --name "$name" --spawn="$spawn" "${create[@]}" "$@"
    status=$?

    if [ -n "$watcher" ]; then
        pkill -P "$watcher"
        kill "$watcher" 2>/dev/null
    fi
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

#!/bin/bash
# Supervise `claude remote-control` (Remote Control server mode).
#
# The server gives up after an extended network outage (roughly 10 minutes
# without a connection, per the Claude Code docs) and can also exit for
# other reasons: a policy change, a failed login, a crash or the OOM killer.
# Nothing else would start it again, so the host would stay unreachable
# until someone opens the panel or restarts the add-on. This loop restarts
# it with a back-off, so a lasting failure (no login, Remote Control turned
# off) does not spin, and resets the back-off after a run that lasted a while.
#
# Runs as the tmux session command (see get_session_command in run.sh), so
# it is plain bash without bashio. Usage:
#   remote-control-server.sh <name> <spawn-mode> [extra remote-control flags...]

name="${1:-Home Assistant}"
spawn="${2:-same-dir}"
shift 2 2>/dev/null || shift $#

readonly MIN_DELAY=10
readonly MAX_DELAY=300
# A run at least this long did not fail at startup, so the next restart
# comes quickly again. This separates "exits right away" (no login, Remote
# Control off: back off) from "ran a while, then ended" (including the
# ~10-minute give-up after a network outage: restart soon). Any value well
# above a failed start works; it does not need to match the 10 minutes.
readonly LONG_RUN=300

# Messages go to the tmux pane and, when it is reachable, to the add-on log
# (stdout of PID 1), so exits show up in the Supervisor log as well.
log() {
    local line
    line="[remote-control] $(date '+%Y-%m-%d %H:%M:%S') $*"
    echo "$line"
    if [ -w /proc/1/fd/1 ]; then
        echo "$line" >> /proc/1/fd/1 2>/dev/null || true
    fi
}

# Ctrl+C in the pane stops the loop on purpose; reopening the panel starts
# the session (and with it the server) again.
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

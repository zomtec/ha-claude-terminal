#!/bin/bash
# Boot the add-on image and check it from outside.
# Usage: tests/boot-test.sh <image>
#
# There is no Supervisor here: options come from the options.json each test
# writes. bashio and ha-mcp log that they can't reach it; any other ERROR is
# ours.

set -euo pipefail

image=$1
name=boot-test
data=""

fail() { echo "FAIL ($mode): $*"; docker logs "$name" 2>&1 | tail -n 80; exit 1; }
status() { curl -s -o /dev/null -w '%{http_code}' --max-time 5 "$@" || true; }
in_addon() { docker exec "$name" "$@"; }
log_count() { docker logs "$name" 2>&1 | grep -c -- "$1" || true; }

# wait_for <seconds> <what> <command...>
wait_for() {
    local deadline=$((SECONDS + $1)) what=$2
    shift 2
    until "$@" >/dev/null 2>&1; do
        [ "$SECONDS" -lt "$deadline" ] || fail "$what"
        [ "$(docker inspect -f '{{.State.Running}}' "$name")" = "true" ] || fail "the add-on stopped"
        sleep 1
    done
}

# start <mode> <options.json> [docker args...]
start() {
    mode=$1
    data=${data:-$(mktemp -d)}
    echo "$2" > "$data/options.json"
    shift 2
    docker run -d --name "$name" -p 7681:7681 -v "$data:/data" -v "$(mktemp -d):/config" \
        "$@" "$image" >/dev/null
    wait_for 60 "the terminal did not answer on port 7681 within 60s" \
        in_addon curl -fsS http://127.0.0.1:7681/
}

finish() {
    local ip
    ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' "$name")
    [ "$(status "http://$ip:7682/")" = 000 ] || fail "ttyd answers on $ip:7682; it must listen on loopback only"
    if docker logs "$name" 2>&1 | grep 'ERROR' \
        | grep -v -e 'Supervisor API' -e 'Something went wrong contacting the API' \
            -e 'websocket_client ERROR: WebSocket connection failed'; then
        fail "startup logged an ERROR"
    fi
    docker rm -f "$name" >/dev/null
    data=""
    echo "OK ($mode)"
}

trap 'docker rm -f "$name" >/dev/null 2>&1 || true' EXIT

# --- The image itself ---
docker run --rm --entrypoint /bin/bash "$image" -c '
    set -e
    for bin in node npm claude git tmux ttyd nginx jq curl uv; do command -v "$bin" >/dev/null; done
    for script in /run.sh /opt/scripts/*.sh; do test -x "$script"; done
    claude --version
    # ttyd-extras.js went into the terminal page exactly once
    page=/opt/ttyd/index.html
    [ "$(grep -c "win.ClaudeTerminal = api" "$page")" = 1 ]
    [ "$(grep -o "</body>" "$page" | wc -l)" = 1 ]
' || { echo "FAIL: image contents"; exit 1; }

# --- Without a Supervisor the terminal is open to any address ---
shell='{"auto_launch_claude": false, "claude_auto_update": false, "enable_ha_mcp": false}'
start open "$shell"
[ "$(status http://localhost:7681/)" = 200 ] || fail "an outside client must get in"
[ "$(status -H 'Origin: http://localhost:7681' http://localhost:7681/)" = 200 ] || fail "the terminal's own page must get in"
[ "$(status -H 'Origin: http://other.example' http://localhost:7681/)" = 403 ] || fail "another web page must not get in"
finish

# --- With a Supervisor that does not answer, only ingress gets in (#146) ---
start closed "$shell" -e SUPERVISOR_TOKEN=ci-no-supervisor
[ "$(status http://localhost:7681/)" = 403 ] || fail "an outside client must not get in"
finish

# --- ha-mcp starts and is registered; it runs without Home Assistant too ---
# The wrapper records the arguments of every claude call
data=$(mktemp -d)
mkdir -p "$data/home/.local/bin"
cat > "$data/home/.local/bin/claude" <<'WRAPPER'
#!/bin/bash
printf '%s\n' "$@" >> /data/args
exec /usr/local/bin/claude "$@"
WRAPPER
chmod +x "$data/home/.local/bin/claude"
start ha-mcp '{"auto_launch_claude": false, "claude_auto_update": false}' -e SUPERVISOR_TOKEN=ci-no-supervisor
wait_for 120 "ha-mcp did not start" in_addon curl -s -o /dev/null http://127.0.0.1:9584/up
answer=$(in_addon bash -c 'curl -s --max-time 30 "http://127.0.0.1:9584$(cat /data/ha-mcp/secret_path)" \
    -H "Content-Type: application/json" -H "Accept: application/json, text/event-stream" \
    -d "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-06-18\",\"capabilities\":{},\"clientInfo\":{\"name\":\"boot-test\",\"version\":\"1\"}}}"')
wanted=$(in_addon sed -n 's/^ha-mcp==//p' /opt/ha-mcp/requirements.txt)
[[ "$answer" == *"\"version\":\"$wanted\""* ]] || fail "ha-mcp $wanted does not answer: ${answer:0:300}"
in_addon bash -c '[ "$(jq -r ".mcpServers[\"home-assistant\"] | .type + .url" /data/home/.claude.json)" \
    = "httphttp://127.0.0.1:9584$(cat /data/ha-mcp/secret_path)" ]' || fail "ha-mcp is not registered for every directory"
# The secret path is in no process argument; -f keeps it out of grep's own
in_addon grep -q home-assistant /data/args || fail "the registration did not go through the wrapper"
if in_addon bash -c 'cat /data/args /proc/[0-9]*/cmdline 2>/dev/null | grep -qaF -f /data/ha-mcp/secret_path'; then
    fail "the secret path of ha-mcp shows in process arguments"
fi
finish

# --- Remote Control server mode, with a stand-in for the installed Claude ---
data=$(mktemp -d)
mkdir -p "$data/home/.local/bin" "$data/home/.claude/projects/p"
cat > "$data/home/.local/bin/claude" <<'STUB'
#!/bin/bash
case "$1" in
    --version) echo "0.0.0 (stand-in)" ;;
    remote-control)
        printf '%s\n' "$@" > /data/args
        exec -a "claude remote-control" bash -c 'trap "exit 0" TERM; while :; do sleep 1; done'
        ;;
esac
STUB
chmod +x "$data/home/.local/bin/claude"
touch -d '2 hours ago' "$data/home/.claude/projects/p/old.jsonl"

server='{"remote_control_mode": "server", "remote_control_name": "It'\''s CI",
    "claude_extra_args": "--debug-file '\''/tmp/a b'\''", "enable_ha_mcp": false}'
start server "$server" -e SUPERVISOR_TOKEN=ci-no-supervisor \
    -e RESTART_DELAY=2 -e SESSION_CHECK_INTERVAL=2 -e SERVER_UPDATE_INTERVAL=10
wait_for 30 "the Remote Control server did not start" in_addon test -s /data/args
expected=$(printf '%s\n' remote-control --name "It's CI" --spawn=same-dir --debug-file '/tmp/a b')
[ "$(in_addon cat /data/args)" = "$expected" ] || fail "wrong server arguments: $(in_addon cat /data/args)"
doctor=$(in_addon bash -c 'PATH=/data/home/.local/bin:$PATH claude-doctor' || true)
echo "$doctor"
[[ "$doctor" == *"(/data/home/.local/bin/claude)"* ]] || fail "claude-doctor does not check the installed Claude Code"

[ "$(in_addon tmux show -sv get-clipboard)" = off ] || fail "programs can read the clipboard from tmux"
if in_addon tmux list-keys -T root | grep MouseDown3; then fail "right-click opens a tmux menu"; fi

# The stand-in never matches the installed file, so the updater restarts it
in_addon tmux new-window -t claude 'sleep 100000'
window=$(in_addon tmux list-panes -t claude -F '#{pane_pid}')
starts=$(log_count 'Starting the Remote Control server')
wait_for 60 "the updater did not restart the idle server" \
    bash -c "[ \$(docker logs $name 2>&1 | grep -c 'Starting the Remote Control server') -gt $starts ]"
[ "$(log_count 'Restarting the idle Claude server')" -gt 0 ] || fail "the server restarted for another reason"
in_addon kill -0 "$window" || fail "the update closed the second tmux window"

in_addon tmux kill-server
wait_for 30 "the terminal session did not come back" in_addon tmux has-session -t =claude
finish

echo "All boot tests passed"

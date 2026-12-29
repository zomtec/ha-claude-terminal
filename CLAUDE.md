# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

This repository (`zomtec/ha-claude-terminal`, a fork of `heytcass/home-assistant-addons` at 2.7.0) contains the **Claude Terminal** add-on: Claude Code CLI in a browser terminal (ttyd + tmux), as a Home Assistant add-on. The design goal is to stay thin — the add-on's job is running Claude Code reliably, not wrapping it in extra UI.

## Development Environment

### Commands
```bash
# Build
podman build -t local/claude-terminal ./claude-terminal

# Run locally
podman run -p 7681:7681 -v $(pwd)/config:/config local/claude-terminal

# Lint
hadolint ./claude-terminal/Dockerfile
shellcheck -s bash -e SC1008 -e SC1091 claude-terminal/run.sh claude-terminal/scripts/*.sh tests/*.sh

# Unit tests (browser page script, login URL, extra packages)
node --test tests/*.test.js

# Boot test of a built image
tests/boot-test.sh local/claude-terminal

# Test endpoint
curl -X GET http://localhost:7681/
```

## Architecture

### Add-on Structure (claude-terminal/)
- **config.yaml** - Home Assistant add-on configuration (options schema, ingress, volume maps)
- **Dockerfile** - Alpine-based image; all runtime packages (ttyd, tmux, nodejs, uv, ...) are baked in so startup never depends on the network
- **requirements.txt**, **ha-mcp/requirements.txt** - Pinned uv and ha-mcp versions, kept separate so Dependabot can update them. The second is not installed into the image; setup-ha-mcp.sh reads the version from it
- **Images** (amd64, aarch64) are prebuilt on GHCR and pulled by the Supervisor. **They are built only when a merge to main bumps `version` in config.yaml** (release.yml publishes, then tags `v<version>`) — any other merge ships nothing to users. Static labels live in the Dockerfile, version and architecture labels in release.yml
- **run.sh** - Startup script: environment/persistence setup, background Claude auto-update, ttyd launch
- **scripts/** - Support scripts copied to `/opt/scripts/` (welcome banner, health check, login URL, MCP setup, persist-install, Remote Control server loop, ha-mcp wait, tmux config, nginx configs, and `ttyd-extras.js` + `build-ttyd-index.sh` for the browser page)

### Container Execution Flow
1. `init_environment` — point HOME/XDG at `/data` (persistent), prepend `/data/home/.local/bin` to PATH, prune old Claude Code versions and the uv cache
2. `setup_commands` — link `welcome`, `persist-install`, `claude-doctor`, `claude-login-url`, `login-url-watcher` into `/usr/local/bin`
3. `update_claude` — background install/update of the native Claude Code build into `/data` (skipped when `claude_auto_update: false`); `start_version_pruner` and `start_server_updater` (server mode: stops an idle server so it restarts on a new version) run alongside
4. `install_persistent_packages` — user-configured apk/pip packages, in the background
5. `start_login_url_watcher` — posts Claude's login URL as a Home Assistant notification
6. `setup_ha_mcp` — run one ha-mcp HTTP server on `127.0.0.1:9584` in the background and register it with `claude mcp add --scope user`
7. `start_ingress_proxy` — nginx on 7681 in front of ttyd, admitting only the Supervisor's ingress proxy (172.30.32.2) and loopback
8. `start_web_terminal` — start the tmux session, then `exec ttyd` on `127.0.0.1:7682` running `tmux new-session -A -s claude 'claude [flags]'` (`remote-control-server.sh` with `remote_control_mode: server`, a plain shell when `auto_launch_claude: false`); in server mode `start_session_keeper` brings the session back if it ends

### Key Design Rules
- **Issue numbers up to 2.7.0** (`#146` etc.) refer to `heytcass/home-assistant-addons`.
- **Nothing on the boot path may hit the network or block on input.** Network work (updates, extra packages) is backgrounded; the image's own packages are baked in.
- **Options come from `/data/options.json`** through `option <name> [default]` in run.sh, never from `bashio::config`: that asks the Supervisor API, and a failed read looks like an option turned off. The Supervisor writes the file before every start.
- **Never address the tmux session's active window** (`-t claude`) from a background script: the user may have opened a second one.
- **Only the ingress proxy may reach the terminal.** All add-ons share the hassio Docker network and ttyd has no auth, so ttyd stays on loopback and nginx (`scripts/nginx.conf`) admits only 172.30.32.2. Two deliberate exceptions open the gate to any client: the user published 7681/tcp on the host (documented trade-off, logged as a warning), or there is no Supervisor at all (no `SUPERVISOR_TOKEN`: local podman runs, CI). If the Supervisor port lookup fails, the gate stays closed. With the gate open, nginx refuses browsers whose `Origin` is another page. Never bind ttyd to a routable address.
- **ha-mcp stays on loopback.** `scripts/nginx-ha-mcp.conf` (port 9583, closed by default) forwards only its settings page, never the MCP endpoint. Its secret path must not reach the log except in the settings link.
- **Everything persistent lives in `/data`** (HOME is `/data/home`). The container filesystem is recreated on every restart.
- **Two Claude copies exist**: the native musl binary baked into the image at `/usr/local/bin/claude` (fallback, frozen at build time, fetched straight from the npm registry) and the native install in `/data/home/.local/bin` (persists, self-updates, wins via PATH).
- **ttyd's own page, plus one script.** Browser-side code lives in `scripts/ttyd-extras.js` (OSC 52 clipboard, Shift+Enter, key bar and login link on touch devices), which `build-ttyd-index.sh` injects into ttyd's built-in page at image build; run.sh serves it with `ttyd --index`. The key bar and login link only stand in for what touch devices can't do in the terminal; add no other UI. Change nothing else in that page, and never put a Node/Express wrapper in front of ttyd. Its unit tests are in `tests/`.
- **No custom session UI.** tmux `new-session -A` handles reconnects; Claude Code's own `-c`/`-r` handle continue/resume.

## Working in Threads

- **One thread per pull request.** A thread takes care of a single pull request, including its review findings and CI fixes. Once it is merged, the thread reports the result and any open items and is closed. The next pull request starts in a new thread, even if it belongs to the same plan.
- **A plan for larger changes may have its own thread** that manages the plan. That thread does not implement any pull requests itself.
- **Have larger or complex changes reviewed** by a second, independent Claude in a separate review thread before merging.

## Development Notes

### Local Container Testing
```bash
# Build test version
podman build -t local/claude-terminal:test ./claude-terminal

# Run test container
mkdir -p /tmp/test-data
echo '{"auto_launch_claude": false}' > /tmp/test-data/options.json
podman run -d --name test-claude-dev -p 7681:7681 \
  -v /tmp/test-config:/config -v /tmp/test-data:/data local/claude-terminal:test

# Check logs / test at http://localhost:7681
podman logs -f test-claude-dev

# Hot-reload a script without rebuilding
podman cp ./claude-terminal/scripts/welcome.sh test-claude-dev:/opt/scripts/
podman exec test-claude-dev chmod +x /opt/scripts/welcome.sh

# Stop and cleanup
podman stop test-claude-dev && podman rm test-claude-dev
```

Without a Supervisor, `bashio::app.*` calls log `ERROR` lines of their own; they are harmless.

### Production Testing
- **Local Testing**: Run the container (see above) and open localhost:7681
- **Container Health**: Check logs with `podman logs <container-id>`
- **Diagnostics**: Run `claude-doctor` inside the terminal for environment/network checks

### File Conventions
- **Shell Scripts**: `#!/usr/bin/with-contenv bashio` for boot-path scripts; plain `#!/bin/bash` for scripts that run inside the user's terminal (with-contenv resets PATH and HOME)
- **Indentation**: 2 spaces for YAML, 4 spaces for shell scripts
- **Error Handling**: Use `bashio::log.error` for error reporting; never let a non-essential step kill startup
- **Permissions**: Credential files must have 600 permissions
- **CI**: shellcheck (warning severity), hadolint (error threshold), and `tests/boot-test.sh` (shell mode, closed gate, ha-mcp, Remote Control server mode; no ERROR beyond bashio's own Supervisor-API ones) run on PRs, the boot test also before every release push; keep all clean. Actions are pinned to commit ids; Dependabot updates them
- **Releasing**: test on a real HA box first (test branch, see DEVELOPMENT.md), then merge one commit that bumps `version` in config.yaml plus a CHANGELOG entry; release.yml builds, tags `v<version>` and publishes. See DEVELOPMENT.md → Releasing

### Key Environment Variables (set by run.sh / Dockerfile)
- `HOME=/data/home`
- `ANTHROPIC_CONFIG_DIR=/data/.config/claude`
- `IS_SANDBOX=1` (image env — allows `--dangerously-skip-permissions` as root)
- `npm_config_cache=/tmp/npm-cache` (image env — keeps caches out of HA backups)

### Important Constraints
- Add-on targets Home Assistant OS (Alpine Linux base); amd64 + aarch64 only (32-bit ARM dropped in 2.5.0)
- Must handle credential/session persistence across container restarts
- `/data` is included in HA backups — never let caches or reproducible artifacts accumulate there

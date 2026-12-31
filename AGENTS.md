# AGENTS.md

This file is the single source of rules for coding agents working on this repository. `CLAUDE.md` only imports it, and other instructions should only link to it. Change rules here, nowhere else.

"The maintainer" is zomtec, the owner of this repository. "The live installation" is the maintainer's own Home Assistant, which runs the add-on in daily use.

## Project Overview

This repository (`zomtec/ha-claude-terminal`, public, a fork of `heytcass/home-assistant-addons` at 2.7.0) contains the **Claude Terminal** add-on: Claude Code CLI in a browser terminal (ttyd + tmux), as a Home Assistant add-on. It also keeps Remote Control running. The design goal is to stay thin — the add-on's job is running Claude Code reliably, not wrapping it in extra UI.

**Top priority: the add-on on the live installation must not go down.**

Before every change, read this file (architecture, fixed rules) and `DEVELOPMENT.md` (checks, testing, releasing). Keep both up to date when something changes.

## Permissions

Allowed without asking:
- Read the repository, logs, release notes and source code.
- Create branches, commit, push and open pull requests.
- Provide a test branch for the live installation.
- Check the live installation read-only.

Only after the maintainer's explicit yes to the specific action:
- Merge to `main`, including Dependabot pull requests.
- Publish. A merge that changes `version` in `config.yaml` publishes immediately; say so when asking.
- Remove or rename options, change default values or paths.
- Delete branches, tags, releases or images, and change repository settings.
- Anything that changes something on the live installation.

Done by the maintainer only:
- Install, update, restart and remove add-ons.
- Enter credentials.

Never:
- Force-push, or push directly to `main`.
- Open issues or pull requests, or comment, in the original repository (`heytcass/home-assistant-addons`). The fork is maintained independently. Suggest useful changes from the original to the maintainer instead.
- Read, print or store credentials, tokens, `.credentials.json`, `.key` files or the secret `/private_...` path of ha-mcp.
- Disable or skip a test to turn the checks green.

## Public Repository

- Everything in the repository is in English, including commits and pull requests.
- The only author name is "zomtec". The maintainer's real name, email address, IP addresses and device ids do not belong in the repository.
- Logs from the live installation contain identifiers. Do not publish them, not in issues or pull requests either.
- Before every push, check that none of this is included.

## Style

- `DOCS.md` only explains what can be configured and what it does. No technical background.
- Code comments: one or two lines at most, only the why.
- Changelog: short points from the user's point of view. State breaking changes clearly.
- Every option is in `config.yaml` (default and schema), `translations/en.yaml` and `DOCS.md`.
- Prefer the simplest solution and remove what is no longer needed.
- One topic per branch and pull request. Bundle small updates in one patch release.

## Workflow for a Change

1. Establish the cause or the goal first. Back statements with source code, documentation or logs. Mark assumptions as such.
2. Make the change on its own branch and run the same checks locally as GitHub does, without extra exceptions.
3. Open a pull request. It states what changes and what has not been tested yet.
4. For changes that reach the add-on, provide a test version (see Testing on the Live Installation).
5. After the test, ask the maintainer whether to merge and publish. If anything in the add-on changes after that, test again and ask again.
6. After the merge, check the release run, the release page and that both images (amd64 and aarch64) can be pulled without logging in.
7. The maintainer updates the add-on. Then check the live installation read-only and report briefly.

Versions: patch for fixes and dependencies, minor for new options, major for anything that breaks existing settings.

## Working in Threads

- **One thread per pull request.** A thread takes care of a single pull request, including its review findings and CI fixes. Once it is merged, the thread reports the result and any open items and is closed. The next pull request starts in a new thread, even if it belongs to the same plan.
- **A plan for larger changes may have its own thread** that manages the plan. That thread does not implement any pull requests itself.
- **Have larger or complex changes reviewed** by a second, independent Claude in a separate review thread before merging.

## Testing on the Live Installation

- The test version runs as a second add-on, "Claude Terminal (test)", with its own data next to the regular one. The steps are in `DEVELOPMENT.md`.
- The test branch is the state of the pull request plus one test commit. That commit never goes to `main`.
- Give the maintainer the full repository address with `#<branch>` and short, numbered steps. Say whether a login is needed.
- If something can't be checked from outside, the test version writes it to the log at startup, for example whether a folder is writable. File names and contents do not belong there.
- Let the test version run for a few minutes before reporting. The Claude installation runs in the background and takes some time.
- The regular add-on is never uninstalled. Its data cannot be recreated: login, tokens and the device id that sessions depend on. If Home Assistant wants to delete something during setup, tell the maintainer to cancel.
- After the test, remind the maintainer to remove the test add-on and its repository from the store.

After every update, check on the live installation:
- Version and state of the add-on
- Warnings and errors in the add-on and Supervisor logs, including notices about deprecated entries
- Remote Control runs without interruption, the device id is unchanged
- Exactly one ha-mcp process, queries work
- `/config`, `/addon_configs` and `/share` are writable
- Free memory

## Access to the Live Installation

- Use only the access the maintainer has set up. If the installation is unreachable, report it and do not look for a workaround.
- Access is read-only when working on this repository. The Home Assistant configuration in `/config` does not belong to this project and is never changed from here, including any agent instructions stored there.
- Rules and blocks set up on the installation itself apply as well. Do not bypass them.
- During an update or restart of the add-on the installation is briefly unreachable. That is not an error.

## Dependencies

- Dependabot reports updates monthly for GitHub Actions, the base image, uv and ha-mcp. Read the release notes, check the effect on this add-on and suggest what to adopt.
- For uv, also test starting, cleaning up and turning off ha-mcp.
- For a new ha-mcp version, check the required Home Assistant version, the required Python version and renamed tools. Name renamed tools to the maintainer, because allow and deny lists depend on the names.
- The daily "Claude Code compatibility" workflow checks whether the newest Claude starts in the published image and opens an issue if it does not. Follow up on such issues.

## Lessons Learned

- Do not use `--no-create-session-in-dir`. It gave the Remote Control server a new device id on every start, and the approval and sessions were lost.
- ha-mcp runs as one shared server for all sessions. Each session used to start its own, and leftover processes filled the memory.
- ha-mcp needs the Supervisor token in its environment. Without it, the add-on list and logs are blocked (403).
- A running server is switched to a new Claude version only while idle. The version currently running must not be deleted.
- The folders in `config.yaml` have fixed paths because Home Assistant otherwise mounts them under other names.
- The image contains BusyBox. Commands such as `mktemp` and `realpath` behave differently there than on a regular Linux.
- Known in the log and so far without effect: `realpath: --: No such file or directory`, `Could not announce this server to Home Assistant` and `s6-rc.d is empty`.

## Collaboration

- Result first, short and in full sentences. No walls of text.
- Separate clearly: tested on the live installation, tested only locally or on GitHub, not tested.
- If something unexpected happens, stop and report it.
- For decisions, give a recommendation with a short reason.
- What later sessions need to know goes into the project memory. What applies to everyone working on the add-on goes into the repository.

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
6. `setup_ha_mcp` — run one ha-mcp HTTP server on `127.0.0.1:9584` in the background and register it with `claude mcp add-json --scope user`
7. `start_ingress_proxy` — nginx on 7681 in front of ttyd, admitting only the Supervisor's ingress proxy (172.30.32.2) and loopback
8. `start_web_terminal` — start the tmux session, then `exec ttyd` on `127.0.0.1:7682` running `tmux new-session -A -s claude 'claude [flags]'` (`remote-control-server.sh` with `remote_control_mode: server`, a plain shell when `auto_launch_claude: false`); in server mode `start_session_keeper` brings the session back if it ends

### Key Design Rules
- **Issue numbers up to 2.7.0** (`#146` etc.) refer to `heytcass/home-assistant-addons`.
- **Nothing on the boot path may hit the network or block on input.** Network work (updates, extra packages) is backgrounded; the image's own packages are baked in.
- **Options come from `/data/options.json`** through `option <name> [default]` in run.sh, never from `bashio::config`: that asks the Supervisor API, and a failed read looks like an option turned off. The Supervisor writes the file before every start.
- **Never address the tmux session's active window** (`-t claude`) from a background script: the user may have opened a second one.
- **Only the ingress proxy may reach the terminal.** All add-ons share the hassio Docker network and ttyd has no auth, so ttyd stays on loopback and nginx (`scripts/nginx.conf`) admits only 172.30.32.2. Two deliberate exceptions open the gate to any client: the user published 7681/tcp on the host (documented trade-off, logged as a warning), or there is no Supervisor at all (no `SUPERVISOR_TOKEN`: local podman runs, CI). If the Supervisor port lookup fails, the gate stays closed. With the gate open, nginx refuses browsers whose `Origin` is another page. Never bind ttyd to a routable address.
- **ha-mcp stays on loopback.** `scripts/nginx-ha-mcp.conf` (port 9583, closed by default) forwards only its settings page, never the MCP endpoint. Its secret path must not reach the log except in the settings link, and never a process argument, which every process list shows.
- **Everything persistent lives in `/data`** (HOME is `/data/home`). The container filesystem is recreated on every restart.
- **Two Claude copies exist**: the native musl binary baked into the image at `/usr/local/bin/claude` (fallback, frozen at build time, fetched straight from the npm registry) and the native install in `/data/home/.local/bin` (persists, self-updates, wins via PATH).
- **ttyd's own page, plus one script.** Browser-side code lives in `scripts/ttyd-extras.js` (OSC 52 clipboard, Shift+Enter, reconnect, key bar and login link on touch devices), which `build-ttyd-index.sh` injects into ttyd's built-in page at image build; run.sh serves it with `ttyd --index`. The key bar and login link only stand in for what touch devices can't do in the terminal; add no other UI. Change nothing else in that page, and never put a Node/Express wrapper in front of ttyd. Its unit tests are in `tests/`.
- **No custom session UI.** tmux `new-session -A` handles reconnects; Claude Code's own `-c`/`-r` handle continue/resume.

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

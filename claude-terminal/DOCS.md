# Claude Terminal

Claude Code in a web terminal, as a Home Assistant add-on.

## About

This add-on runs Anthropic's [Claude Code](https://docs.anthropic.com/en/docs/claude-code) CLI in a browser-based terminal (ttyd + tmux) with your Home Assistant configuration mounted. Open it from the sidebar, log in once, and ask Claude to write automations, debug YAML, or manage your setup.

## Installation

1. Add `https://github.com/zomtec/ha-claude-terminal` to your Home Assistant add-on store
2. Install the Claude Terminal add-on
3. Start the add-on
4. Click "OPEN WEB UI" to access the terminal
5. On first use, run through the OAuth login: a **"Claude Code login"** notification with a clickable authorize link appears in Home Assistant (bell icon) within a few seconds. Open it, authorize, and paste the code you get back into the terminal

Your credentials are stored under `/data` and persist across restarts and add-on updates, so you won't need to log in again.

## Options

| Option | Default | Description |
|--------|---------|-------------|
| `auto_launch_claude` | `true` | Start Claude immediately when the terminal opens. Set to `false` to get a shell instead (run `claude` yourself). |
| `claude_auto_update` | `true` | Keep Claude Code current: installs the official native build into `/data` and updates it in the background on each startup. In `server` mode a running server is also updated, once its sessions have been idle for 30 minutes. |
| `working_directory` | `""` | Directory the terminal session starts in (default `/config`), e.g. `/config/ai_repo`. Claude asks its one-time folder-trust question on first use of a new directory. A non-existent path falls back to `/config` with a warning. |
| `claude_code_oauth_token` | `""` | Long-lived token from `claude setup-token`, for non-interactive authentication — useful when the OAuth browser flow is impractical. Note: token auth cannot establish [Remote Control](https://code.claude.com/docs/en/remote-control) sessions; use the normal login for that. Stored in the add-on configuration (masked in the UI, but included in HA backups like all add-on options). |
| `dangerously_skip_permissions` | `false` | Launch Claude with `--dangerously-skip-permissions` (no confirmation prompts). **Read the security note below.** |
| `remote_control_mode` | `off` | [Remote Control](https://code.claude.com/docs/en/remote-control). `interactive`: the terminal session also appears in the Claude app and at claude.ai/code. `server`: the Claude app and claude.ai/code start their own sessions here. In `server` mode, `claude_extra_args` takes only `remote-control` flags and `dangerously_skip_permissions` does not apply. |
| `remote_control_name` | `"Home Assistant"` | Name of the server in the Claude app and at claude.ai/code (`server` mode only). |
| `remote_control_spawn` | `same-dir` | How the server creates sessions (`server` mode only): `same-dir` (shared directory), `worktree` (one git worktree per session) or `session` (a single session). |
| `claude_extra_args` | `""` | Extra flags appended to every Claude launch, e.g. `--model claude-sonnet-5`. Parsed like a shell command line, so quoting works: `--append-system-prompt 'be terse'` arrives as one argument. |
| `enable_ha_mcp` | `true` | Register the [ha-mcp](https://github.com/homeassistant-ai/ha-mcp) MCP server so Claude can control Home Assistant directly. Off removes it and its downloads. |
| `ha_mcp_version` | `""` | ha-mcp release to run, e.g. `9.5.0`. Empty runs the one tested with this add-on version, which needs Home Assistant 2026.12. |
| `ha_mcp_settings_ui` | `false` | Start the ha-mcp settings web UI. To open it, also set a host port for `9583/tcp` under Network; the link is in the add-on log. Some settings there have no effect in this add-on, among them read-only mode, tool search and automatic backups. |
| `persistent_apk_packages` | `[]` | APK packages reinstalled in the background on every startup. |
| `persistent_pip_packages` | `[]` | Python packages reinstalled in the background on every startup. |

## Usage

With default settings, Claude launches automatically inside a tmux session named `claude`. Navigating away in Home Assistant and coming back reattaches to the same session — your conversation survives.

Useful commands (in shell mode, or after exiting Claude):

```bash
claude          # start Claude Code
claude -c       # continue the most recent conversation
claude -r       # pick a past conversation to resume
claude-doctor   # diagnose network, auth, and environment issues
claude-login-url   # save the OAuth login URL to /config (see Troubleshooting)
persist-install apk htop   # install packages that survive restarts
```

### Terminal tips

- **Reconnecting**: after sleep, a network drop or a restart of the add-on or Home Assistant, the terminal reconnects by itself, usually within a few seconds of the add-on being reachable. If you ended or detached the session yourself, press `Enter` to open it again.
- **Scrolling**: use the mouse wheel — tmux copy-mode opens automatically. Press `q` to jump back to the bottom.
- **Copying**: drag to select, or double-click a word or triple-click a line. When you let go, the selection is copied to your clipboard and a small "Copied to clipboard" message appears in the corner. This works for Claude Code's own copy actions too (such as "press c to copy").
- **If the browser blocks it** (common on iPhones and iPads, and over plain-HTTP Home Assistant): a **Tap here to copy** message appears instead. Tap or click it. If that doesn't work either, hold **Shift** while you drag (**Option** on macOS). That bypasses tmux and uses the browser terminal's own selection, which is copied as soon as you release (a ✂ flashes). Wrapped lines are copied with line breaks, so rejoin long ones (like URLs) by hand.
- **Your own tmux settings**: put them in `~/.tmux.local.conf` (`/data/home/.tmux.local.conf`). `~/.tmux.conf` is rewritten from the add-on on every start, and it sources `~/.tmux.local.conf` last, so your settings win and survive restarts.
- **Pasting**: use `Ctrl+Shift+V` (or right-click, depending on browser).
- **New line without sending**: `Shift+Enter` inserts a line break in Claude's prompt (the terminal sends `\` + Enter for it, which Claude Code treats as a newline). `/terminal-setup` isn't needed and can't configure this browser terminal.

- **Phones and tablets**: a key bar below the terminal has Esc, Tab, Ctrl, the arrow keys and **Paste**, e.g. for the login code. iPhones and iPads ask you to confirm with a small **Paste** bubble. Tap **Ctrl**, then type the letter, e.g. `C` to interrupt. Tap **Ctrl** again to cancel it. While Claude shows its login URL, **Open login page** opens it.

### File access

The terminal starts in `/config` (your Home Assistant configuration). Also mounted:

- `/addon_configs` — configuration directories of your other add-ons
- `/share` — the shared folder

## Home Assistant MCP Integration

The bundled [ha-mcp](https://github.com/homeassistant-ai/ha-mcp) server connects Claude to Home Assistant through the Supervisor API — no token setup needed. Claude can query states, control devices, and manage automations, scripts, and dashboards in natural language.

ha-mcp runs once inside the add-on for all Claude sessions. It is downloaded on first start and keeps its settings and backups in `/data/ha-mcp`.

Disable it with `enable_ha_mcp: false` if you don't want Claude to have this access.

## Security notes

**This add-on gives Claude a lot of power by design**: it runs as root in its container, has read/write access to `/config`, `/addon_configs`, and `/share`, and (with MCP enabled) can control devices and modify automations.

**`dangerously_skip_permissions` removes the last human checkpoint.** With it enabled, a misunderstanding — or a prompt injection in any file or web page Claude reads — can modify your HA configuration or actuate devices without asking you first. Leave it off unless you understand and accept that trade-off. A warning banner is printed in the add-on log whenever it is active.

**Only administrators should reach the terminal.** Home Assistant refuses the terminal to users without administrator rights. Older versions of the Supervisor only hide the sidebar entry, so keep Home Assistant up to date if you have accounts for others. Other add-ons can't open the terminal.

**Publishing port 7681 exposes a root shell without a login.** The port is closed by default and not needed. If you set a host port anyway, anyone on your network and any other add-on can open the terminal. Leave it unset unless a firewall protects it.

## Troubleshooting

- **Logging in**: use the link in the **"Claude Code login"** Home Assistant notification rather than copying the URL out of the terminal. The URL is long enough that the terminal wraps it, and both link detection and copying across the wrap can corrupt it — a damaged `state` or `code_challenge` gets you "Invalid request format" or `OAuth error: Request failed with status code 400`. The notification dismisses itself once you're logged in. If it never appears, open a second tmux window (`Ctrl+B` then `C`), run `claude-login-url`, and copy the URL from `/config/claude-login-url.txt` via the File Editor add-on or Samba (switch back with `Ctrl+B` then `L`; delete the file afterwards).
- **Login still fails with a 400**: the code you paste back is single-use and short-lived, and only works in the same `claude` process that printed the URL — so paste it promptly, and start over with a fresh `/login` if the add-on restarted in between. When you paste, Claude masks the code and shows its last few characters; that's normal, and no particular length is expected. If the browser flow keeps failing, skip it: run `claude setup-token` on any machine with a browser, put the token in the `claude_code_oauth_token` option, and restart the add-on (no Remote Control with token auth).
- **Claude exits immediately or behaves oddly**: restart the add-on so the background auto-updater can fetch the latest Claude Code; check the add-on log for update messages.
- **Diagnostics**: run `claude-doctor` in the terminal for connectivity, memory, and environment checks.
- **Authentication problems**: run `/logout` inside Claude, then `/login` again.
- **After restoring a backup**: caches and the self-updating Claude Code are left out of backups. The add-on runs its bundled Claude Code and reinstalls the current one in the background.

## Credits

Based on [Claude Terminal](https://github.com/heytcass/home-assistant-addons) by Tom Cassady and its contributors. Not affiliated with Anthropic.

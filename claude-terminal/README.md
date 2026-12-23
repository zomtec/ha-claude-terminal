# Claude Terminal for Home Assistant

Claude Code in a web terminal, as a Home Assistant add-on.

![Claude Terminal Screenshot](https://github.com/zomtec/ha-claude-terminal/raw/main/claude-terminal/screenshot.png)

*Claude Terminal running in Home Assistant*

## What is Claude Terminal?

This add-on runs Anthropic's [Claude Code](https://docs.anthropic.com/en/docs/claude-code) CLI in a browser-based terminal, directly from your Home Assistant dashboard. It starts in your `/config` directory, so Claude can immediately help with:

- Writing and debugging automations, scripts, and dashboards
- Fixing YAML configuration problems
- Controlling and inspecting Home Assistant via the bundled MCP server
- General coding and troubleshooting

## Features

- **Just Claude Code**: opens straight into Claude — no menus in the way
- **Stays current**: the official native Claude Code build is installed into persistent storage and auto-updated in the background
- **Session persistence**: tmux keeps your conversation alive across browser reloads and HA navigation; scrollback works, and drag-to-select copies to your clipboard
- **Remote Control**: an optional server mode keeps `claude remote-control` running, so you can start sessions from the Claude app
- **Persistent auth**: log in once via OAuth; credentials survive restarts and updates
- **Home Assistant MCP**: bundled [ha-mcp](https://github.com/homeassistant-ai/ha-mcp) server for natural-language control of your instance
- **Broad file access**: `/config`, `/addon_configs`, and `/share` are mounted
- **Persistent packages**: `persist-install` keeps your extra apk/pip tools across restarts
- **Multi-architecture**: amd64 and aarch64 (prebuilt images pulled from GHCR)

## Installation

1. Add `https://github.com/zomtec/ha-claude-terminal` to your Home Assistant add-on store
2. Install the Claude Terminal add-on
3. Start the add-on
4. Click "OPEN WEB UI" or the sidebar icon
5. On first use, log in with the clickable link from the **"Claude Code login"** Home Assistant notification

## Configuration

Works out of the box. All options:

| Option | Default | Description |
|--------|---------|-------------|
| `auto_launch_claude` | `true` | Start Claude on terminal open; `false` gives you a shell |
| `claude_auto_update` | `true` | Keep Claude Code updated automatically |
| `working_directory` | `""` | Directory the session starts in (empty: `/config`) |
| `claude_code_oauth_token` | `""` | Long-lived token from `claude setup-token` instead of the browser login |
| `dangerously_skip_permissions` | `false` | Skip Claude's confirmation prompts (see security note in [DOCS](DOCS.md)) |
| `remote_control_mode` | `off` | Remote Control: `off`, `interactive` or `server` |
| `remote_control_name` | `"Home Assistant"` | Server name (`server` mode only) |
| `remote_control_spawn` | `same-dir` | How the server creates sessions (`server` mode only) |
| `claude_extra_args` | `""` | Extra flags for every Claude launch |
| `enable_ha_mcp` | `true` | Home Assistant MCP server integration |
| `ha_mcp_version` | `""` | ha-mcp release to run (empty: the tested one) |
| `ha_mcp_settings_ui` | `false` | Start the ha-mcp settings web UI (needs a host port for `9583/tcp`) |
| `persistent_apk_packages` | `[]` | APK packages to install on startup |
| `persistent_pip_packages` | `[]` | pip packages to install on startup |

See [DOCS.md](DOCS.md) for full documentation, terminal tips (scrolling, copy/paste), and troubleshooting.

## Useful Links

- [Claude Code Documentation](https://docs.anthropic.com/en/docs/claude-code)
- [Claude Code GitHub Repository](https://github.com/anthropics/claude-code)
- [Home Assistant Apps](https://www.home-assistant.io/apps/)

## Credits

Based on [Claude Terminal](https://github.com/heytcass/home-assistant-addons) by Tom Cassady and its contributors. Not affiliated with Anthropic.

## License

This project is licensed under the MIT License - see the [LICENSE](../LICENSE) file for details.

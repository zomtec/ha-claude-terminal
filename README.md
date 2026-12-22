# Claude Terminal for Home Assistant

This repository contains a custom add-on that integrates Anthropic's Claude Code CLI with Home Assistant.

It is a fork of [heytcass/home-assistant-addons](https://github.com/heytcass/home-assistant-addons), the original Claude Terminal add-on, and is developed independently since version 3.0.0.

## Installation

To add this repository to your Home Assistant instance:

1. Go to **Settings** → **Apps** and select **Install app**
2. In the top-right corner, select the three dots menu, and select **Repositories**
3. Add the URL: `https://github.com/zomtec/ha-claude-terminal`
4. Select **Add**

## Add-ons

### Claude Terminal

A web-based terminal interface with Claude Code CLI pre-installed. This add-on provides a terminal environment directly in your Home Assistant dashboard, allowing you to use Claude's powerful AI capabilities for coding, automation, and configuration tasks.

Features:
- Web terminal access through your Home Assistant UI
- Pre-installed Claude Code CLI that launches automatically and keeps itself up to date
- Remote Control server mode, to start and continue sessions from the Claude app
- Bundled [ha-mcp](https://github.com/homeassistant-ai/ha-mcp) server to read and control Home Assistant
- Direct access to your Home Assistant config directory
- No configuration needed (uses OAuth)
- Access to Claude's complete capabilities including:
  - Code generation and explanation
  - Debugging assistance
  - Home Assistant automation help
  - Learning resources

[Documentation](claude-terminal/DOCS.md) · [Development guide](DEVELOPMENT.md)

## Support

If you have any questions or issues with this add-on, please create an issue in this repository.

## Credits

Thanks to Tom Cassady ([@heytcass](https://github.com/heytcass)) and the contributors of the [original add-on](https://github.com/heytcass/home-assistant-addons), on whose version 2.7.0 this one is based. Developed with the help of Claude Code.

This project is not affiliated with Anthropic, Home Assistant or the original author.

## License

This repository is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.

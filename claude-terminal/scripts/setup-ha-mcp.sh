#!/usr/bin/with-contenv bashio
# ha-mcp (Home Assistant MCP server) for Claude Code. Sourced by run.sh, which
# provides option().
# Repository: https://github.com/homeassistant-ai/ha-mcp

readonly HA_MCP_DATA_DIR="/data/ha-mcp"
readonly HA_MCP_ADDRESS="127.0.0.1:9584"

# Remove the uv cache and all uv-managed Pythons.
ha_mcp_remove_downloads() {
    command -v uv >/dev/null 2>&1 || return 0
    # --no-cache: otherwise uv recreates the cache directory
    timeout 60 uv --no-cache python uninstall --all >/dev/null 2>&1 || true
    if [ -d "${XDG_CACHE_HOME:-/data/.cache}/uv" ] \
        && timeout 60 uv cache clean >/dev/null 2>&1; then
        bashio::log.info "Removed the ha-mcp downloads"
    fi
}

# Print the secret path that guards the server, creating it on first use.
ha_mcp_secret_path() {
    local file="$HA_MCP_DATA_DIR/secret_path"
    if [ ! -s "$file" ]; then
        mkdir -p "$HA_MCP_DATA_DIR"
        (umask 077; echo "/private_$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')" > "$file")
    fi
    cat "$file"
}

# One ha-mcp for all Claude sessions; restarted if it ever stops.
ha_mcp_run_server() {
    local version=$1 secret_path=$2 settings_ui_off=$3
    while true; do
        # --python 3.14: the image's own Python, so nothing is downloaded.
        # --index-strategy unsafe-best-match: the HA wheels index doesn't carry
        # every version, so let uv consider all indexes (#77/#79)
        # ha-mcp needs the inherited SUPERVISOR_TOKEN for logs and app details.
        # awk: keep request lines, which carry the secret path, out of the log.
        # The path never goes into arguments: every process list shows them.
        HOMEASSISTANT_URL="http://supervisor/core" \
        HOMEASSISTANT_TOKEN="$SUPERVISOR_TOKEN" \
        MCP_HOST="${HA_MCP_ADDRESS%:*}" \
        MCP_PORT="${HA_MCP_ADDRESS#*:}" \
        MCP_SECRET_PATH="$secret_path" \
        LOG_LEVEL=WARNING \
        FASTMCP_SHOW_SERVER_BANNER=false \
        HA_MCP_DISABLE_SETTINGS_UI="$settings_ui_off" \
        HA_MCP_CONFIG_DIR="$HA_MCP_DATA_DIR" \
        HAMCP_BACKUP_DIR="$HA_MCP_DATA_DIR/backups" \
            uvx --python 3.14 --index-strategy unsafe-best-match \
            --from "ha-mcp@${version}" ha-mcp-web </dev/null 2>&1 \
            | SECRET="$secret_path" awk '!index($0, ENVIRON["SECRET"]) { print; fflush() }' || true
        bashio::log.warning "ha-mcp stopped; restarting in 10s"
        sleep 10
    done
}

# Drop the registrations in Claude Code. The claude calls here and below run
# on the boot path, so they have a timeout: a claude binary that hangs (#126)
# must not hold up the terminal.
ha_mcp_unregister() {
    local file="$HOME/.claude.json"
    if jq -e --arg dir "$PWD" '.projects[$dir].mcpServers["home-assistant"]' "$file" >/dev/null 2>&1; then
        # Up to 3.1.0: only for /config, and it would win over the user scope
        timeout 30 claude mcp remove --scope local home-assistant >/dev/null 2>&1 || true
    fi
    if [ "${1:-}" != "local" ] && jq -e '.mcpServers["home-assistant"]' "$file" >/dev/null 2>&1; then
        timeout 30 claude mcp remove --scope user home-assistant >/dev/null 2>&1 || true
    fi
}

# Register for every directory (user scope)
ha_mcp_register() {
    local url=$1
    ha_mcp_unregister local
    if [ "$(jq -r '.mcpServers["home-assistant"].url // empty' "$HOME/.claude.json" 2>/dev/null)" = "$url" ]; then
        return 0
    fi
    ha_mcp_unregister
    # "-" reads the entry from stdin, so the secret path is in no argument
    printf '{"type":"http","url":"%s"}' "$url" \
        | timeout 30 claude mcp add-json --scope user home-assistant - >/dev/null
}

configure_ha_mcp_server() {
    if [ "$(option enable_ha_mcp true)" != "true" ]; then
        bashio::log.info "ha-mcp integration is disabled in configuration"
        ha_mcp_unregister
        ha_mcp_remove_downloads
        return 0
    fi

    bashio::log.info "Setting up ha-mcp (Home Assistant MCP Server)..."

    # Check for supervisor token (required for HA API access)
    if [ -z "${SUPERVISOR_TOKEN:-}" ]; then
        bashio::log.warning "SUPERVISOR_TOKEN not available - ha-mcp setup skipped"
        return 0
    fi

    # Check if uv/uvx is available
    if ! command -v uvx &> /dev/null; then
        bashio::log.warning "uvx not found - ha-mcp setup skipped"
        return 0
    fi

    local version settings_ui_off=1 secret_path
    # Default: the release this add-on is tested with, kept up by Dependabot
    version=$(option ha_mcp_version "$(sed -n 's/^ha-mcp==//p' /opt/ha-mcp/requirements.txt)")
    if [ "$(option ha_mcp_settings_ui false)" = "true" ]; then
        settings_ui_off=0
    fi

    secret_path=$(ha_mcp_secret_path) && [ -n "$secret_path" ] || return 1
    ha_mcp_run_server "$version" "$secret_path" "$settings_ui_off" &
    # shellcheck disable=SC2034  # read by run.sh
    HA_MCP_STARTED=true
    bashio::log.info "ha-mcp ${version} starting in background"

    if ! ha_mcp_register "http://${HA_MCP_ADDRESS}${secret_path}"; then
        bashio::log.warning "Failed to register ha-mcp with Claude Code - continuing without MCP integration"
    fi
}

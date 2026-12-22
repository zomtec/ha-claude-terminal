#!/usr/bin/with-contenv bashio
# Setup ha-mcp (Home Assistant MCP Server) for Claude Code
# This script configures Claude Code to use ha-mcp for Home Assistant integration
# Repository: https://github.com/homeassistant-ai/ha-mcp

set -e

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

# Move settings and backups that ha-mcp used to keep loose in /data.
ha_mcp_move_data() {
    local name
    mkdir -p "$HA_MCP_DATA_DIR" || return 0
    if [ -d /data/ha_mcp_backups ] && [ ! -e "$HA_MCP_DATA_DIR/backups" ]; then
        mv /data/ha_mcp_backups "$HA_MCP_DATA_DIR/backups" || true
    fi
    for name in tool_config backup_settings feature_flags theme_prefs \
        approval_pin tool_policy entity_visibility; do
        if [ -f "/data/$name.json" ] && [ ! -e "$HA_MCP_DATA_DIR/$name.json" ]; then
            mv "/data/$name.json" "$HA_MCP_DATA_DIR/" || true
        fi
    done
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
        # -u SUPERVISOR_TOKEN: with it, ha-mcp takes this add-on for its own
        # and ignores what is saved on the settings page.
        # awk: keep request lines, which carry the secret path, out of the log.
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
            env -u SUPERVISOR_TOKEN \
            uvx --python 3.14 --index-strategy unsafe-best-match \
            --from "ha-mcp@${version}" ha-mcp-web </dev/null 2>&1 \
            | awk -v secret="$secret_path" '!index($0, secret) { print; fflush() }' || true
        bashio::log.warning "ha-mcp stopped; restarting in 10s"
        sleep 10
    done
}

# Check if ha-mcp setup should be enabled
configure_ha_mcp_server() {
    local enable_ha_mcp
    enable_ha_mcp=$(bashio::config 'enable_ha_mcp' 'true') || enable_ha_mcp="true"

    if [ "$enable_ha_mcp" != "true" ]; then
        # Undo an earlier registration and its downloads.
        if timeout 30 claude mcp remove home-assistant >/dev/null 2>&1; then
            bashio::log.info "ha-mcp integration is disabled; removed the existing home-assistant MCP server"
        else
            bashio::log.info "ha-mcp integration is disabled in configuration"
        fi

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

    local version
    version=$(bashio::config 'ha_mcp_version' '9.5.0') || version="9.5.0"
    local settings_ui_off=1
    if [ "$(bashio::config 'ha_mcp_settings_ui' 'false')" = "true" ]; then
        settings_ui_off=0
    fi

    # Remove existing ha-mcp configuration if present (to ensure clean state).
    # Both claude calls below run on the boot path, so they must never block
    # startup: a claude binary that wedges (e.g. spinning at 100% CPU on a VM
    # whose virtual CPU masks AVX, #126) would otherwise hang the add-on at
    # "Setting up ha-mcp" forever. These are local config edits — 30s is ample.
    timeout 30 claude mcp remove home-assistant >/dev/null 2>&1 || true

    ha_mcp_move_data

    # Earlier add-on releases downloaded Python 3.13 for ha-mcp.
    timeout 60 uv --no-cache python uninstall 3.13 >/dev/null 2>&1 || true

    local secret_path
    secret_path=$(ha_mcp_secret_path) && [ -n "$secret_path" ] || return 1
    ha_mcp_run_server "$version" "$secret_path" "$settings_ui_off" &
    # shellcheck disable=SC2034  # read by run.sh
    HA_MCP_STARTED=true
    bashio::log.info "ha-mcp ${version} starting in background"

    if ! timeout 30 claude mcp add --transport http home-assistant \
        "http://${HA_MCP_ADDRESS}${secret_path}" >/dev/null; then
        bashio::log.warning "Failed to register ha-mcp with Claude Code - continuing without MCP integration"
    fi
}

# Run setup if executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    configure_ha_mcp_server
fi

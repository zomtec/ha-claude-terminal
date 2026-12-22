#!/usr/bin/with-contenv bashio
# Setup ha-mcp (Home Assistant MCP Server) for Claude Code
# This script configures Claude Code to use ha-mcp for Home Assistant integration
# Repository: https://github.com/homeassistant-ai/ha-mcp

set -e

readonly HA_MCP_DATA_DIR="/data/ha-mcp"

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
    # ha-mcp starts a settings web UI that outlives the MCP process.
    local settings_ui_off=1
    if [ "$(bashio::config 'ha_mcp_settings_ui' 'false')" = "true" ]; then
        settings_ui_off=0
        # Left by the page's Stop button; the option wins.
        rm -f "$HA_MCP_DATA_DIR/settings_ui_disabled"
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

    # --python 3.14: the image's own Python, so nothing is downloaded.
    # --index-strategy unsafe-best-match: the HA wheels index doesn't carry
    # every version, so let uv consider all indexes (#77/#79)
    #
    # HOMEASSISTANT_TOKEN is stored as the literal string ${SUPERVISOR_TOKEN}
    # — single quotes on purpose, so this shell does not expand it. Claude
    # Code expands ${VAR} from its own environment when it launches the MCP
    # server, which keeps the Supervisor token out of the on-disk MCP config
    # under /data (and therefore out of Home Assistant backups). run.sh
    # already runs under with-contenv, so SUPERVISOR_TOKEN is in the
    # environment ttyd, tmux, and claude inherit; tmux.conf also lists it in
    # update-environment so re-attached sessions keep it.
    # shellcheck disable=SC2016  # literal ${SUPERVISOR_TOKEN} is the point
    if timeout 30 claude mcp add home-assistant \
        --env "HOMEASSISTANT_URL=http://supervisor/core" \
        --env 'HOMEASSISTANT_TOKEN=${SUPERVISOR_TOKEN}' \
        --env "HA_MCP_DISABLE_SETTINGS_UI=${settings_ui_off}" \
        --env "HA_MCP_SIDECAR_PORT=9584" \
        --env "HA_MCP_CONFIG_DIR=${HA_MCP_DATA_DIR}" \
        --env "HAMCP_BACKUP_DIR=${HA_MCP_DATA_DIR}/backups" \
        -- uvx --python 3.14 --index-strategy unsafe-best-match "ha-mcp@${version}"; then
        bashio::log.info "ha-mcp ${version} configured for Claude Code"

        # Pre-warm the uv environment in the background so the first MCP
        # connection doesn't hit the client startup timeout
        (uvx --python 3.14 --index-strategy unsafe-best-match \
            --from "ha-mcp@${version}" python -c "" >/dev/null 2>&1 || true) &
        bashio::log.info "Pre-warming ha-mcp environment in background"
    else
        bashio::log.warning "Failed to configure ha-mcp - continuing without MCP integration"
        bashio::log.warning "You can manually run: claude mcp add home-assistant --env HOMEASSISTANT_URL=http://supervisor/core --env 'HOMEASSISTANT_TOKEN=\${SUPERVISOR_TOKEN}' --env HA_MCP_DISABLE_SETTINGS_UI=${settings_ui_off} --env HA_MCP_SIDECAR_PORT=9584 --env HA_MCP_CONFIG_DIR=${HA_MCP_DATA_DIR} --env HAMCP_BACKUP_DIR=${HA_MCP_DATA_DIR}/backups -- uvx --python 3.14 --index-strategy unsafe-best-match ha-mcp@${version}"
    fi
}

# Run setup if executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    configure_ha_mcp_server
fi

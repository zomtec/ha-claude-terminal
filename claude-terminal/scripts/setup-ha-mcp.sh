#!/usr/bin/with-contenv bashio
# Setup ha-mcp (Home Assistant MCP Server) for Claude Code
# This script configures Claude Code to use ha-mcp for Home Assistant integration
# Repository: https://github.com/homeassistant-ai/ha-mcp

set -e

# Python for an ha-mcp version: 3.14 from 9.3.0 on, 3.13 before.
ha_mcp_python() {
    local version="$1" major minor
    if [[ "$version" =~ ^([0-9]+)\.([0-9]+) ]]; then
        major=${BASH_REMATCH[1]}
        minor=${BASH_REMATCH[2]}
        if [ "$major" -lt 9 ] || { [ "$major" -eq 9 ] && [ "$minor" -lt 3 ]; }; then
            echo "3.13"
            return 0
        fi
    fi
    echo "3.14"
}

# Installed uv-managed Pythons as minor versions (e.g. 3.13).
# --no-cache keeps uv from recreating a cleared cache.
ha_mcp_installed_pythons() {
    command -v uv >/dev/null 2>&1 || return 0
    timeout 30 uv --no-cache python list --only-installed --managed-python 2>/dev/null \
        | awk '{print $1}' \
        | sed -nE 's/^[a-z]+-([0-9]+\.[0-9]+)\..*/\1/p' \
        | sort -u
}

ha_mcp_uninstall_python() {
    local python="$1"
    if timeout 60 uv --no-cache python uninstall "$python" >/dev/null 2>&1; then
        bashio::log.info "Removed Python ${python}, not used by ha-mcp"
    fi
}

# Remove the uv cache and all uv-managed Pythons.
ha_mcp_remove_downloads() {
    command -v uv >/dev/null 2>&1 || return 0
    local cache_dir
    if [ -n "$(ha_mcp_installed_pythons)" ] \
        && timeout 60 uv --no-cache python uninstall --all >/dev/null 2>&1; then
        bashio::log.info "Removed the uv-managed Python releases"
    fi
    cache_dir=$(uv cache dir 2>/dev/null) || cache_dir=""
    if [ -n "$cache_dir" ] && [ -d "$cache_dir" ] \
        && timeout 60 uv cache clean >/dev/null 2>&1; then
        bashio::log.info "Cleared the uv cache"
    fi
}

# ha-mcp keeps its own data (settings, backups, logs) here instead of
# loose in /data.
readonly HA_MCP_DATA_DIR="/data/ha-mcp"

# Move ha-mcp files an earlier start left in /data (names as of 9.5.0).
ha_mcp_move_data() {
    local entry moved=false
    mkdir -p "$HA_MCP_DATA_DIR" || return 0
    if [ -d /data/ha_mcp_backups ] && [ ! -e "$HA_MCP_DATA_DIR/backups" ]; then
        mv /data/ha_mcp_backups "$HA_MCP_DATA_DIR/backups" && moved=true
    fi
    for entry in /data/logs /data/tool_config.json \
        /data/tool_metadata.json /data/backup_settings.json \
        /data/feature_flags.json /data/theme_prefs.json \
        /data/approval_pin.json /data/tool_policy.json \
        /data/entity_visibility.json /data/oauth_clients.json \
        /data/oauth_hmac_secret /data/hacs_refresh_marker_*.json \
        /data/settings_ui_disabled /data/sidecar.log /data/ui.state \
        /data/ui.url /data/ui.pid /data/files.lock /data/spawn.lock; do
        [ -e "$entry" ] || continue
        [ -e "$HA_MCP_DATA_DIR/$(basename "$entry")" ] && continue
        mv "$entry" "$HA_MCP_DATA_DIR/" && moved=true
    done
    if [ "$moved" = "true" ]; then
        bashio::log.info "Moved ha-mcp data from /data to ${HA_MCP_DATA_DIR}"
    fi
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
    local python
    python=$(ha_mcp_python "$version")
    # ha-mcp starts a settings web UI that outlives the MCP process.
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

    # Remove Pythons the configured version does not use.
    local installed
    for installed in $(ha_mcp_installed_pythons); do
        [ "$installed" = "$python" ] || ha_mcp_uninstall_python "$installed"
    done

    # uv provides the managed musl Python (persisted under /data).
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
        --env "HA_MCP_CONFIG_DIR=${HA_MCP_DATA_DIR}" \
        --env "HAMCP_BACKUP_DIR=${HA_MCP_DATA_DIR}/backups" \
        -- uvx --python "$python" --index-strategy unsafe-best-match "ha-mcp@${version}"; then
        bashio::log.info "ha-mcp ${version} configured for Claude Code"

        # Pre-warm the uv environment in the background (managed Python
        # download + dependency resolution) so the first MCP connection
        # doesn't hit the client startup timeout
        (uvx --python "$python" --index-strategy unsafe-best-match \
            --from "ha-mcp@${version}" python -c "" >/dev/null 2>&1 || true) &
        bashio::log.info "Pre-warming ha-mcp environment in background"
    else
        bashio::log.warning "Failed to configure ha-mcp - continuing without MCP integration"
        bashio::log.warning "You can manually run: claude mcp add home-assistant --env HOMEASSISTANT_URL=http://supervisor/core --env 'HOMEASSISTANT_TOKEN=\${SUPERVISOR_TOKEN}' --env HA_MCP_DISABLE_SETTINGS_UI=${settings_ui_off} --env HA_MCP_CONFIG_DIR=${HA_MCP_DATA_DIR} --env HAMCP_BACKUP_DIR=${HA_MCP_DATA_DIR}/backups -- uvx --python ${python} --index-strategy unsafe-best-match ha-mcp@${version}"
    fi
}

# Run setup if executed directly
if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
    configure_ha_mcp_server
fi

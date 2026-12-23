#!/bin/bash

# claude-doctor — checks the environment Claude Code runs in. Plain bash, not
# bashio: with-contenv resets PATH, and the check would run on the bundled
# Claude Code instead of the installed one.

errors=0
ok() { printf '\033[32m✓\033[0m %s\n' "$*"; }
fail() { printf '\033[31m✗ %s\033[0m\n' "$*"; errors=$((errors + 1)); }
hint() { printf '  %s\n' "$*"; }

check_resources() {
    local mem_total mem_free disk_free
    mem_total=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
    mem_free=$(awk '/MemAvailable/ {print int($2/1024)}' /proc/meminfo)
    if [ "$mem_free" -lt 256 ]; then
        fail "Memory: only ${mem_free} MB of ${mem_total} MB available"
    else
        ok "Memory: ${mem_free} MB of ${mem_total} MB available"
    fi

    disk_free=$(df -Pm /data | awk 'NR == 2 {print $4}')
    if [ "$disk_free" -lt 500 ]; then
        fail "Disk: only ${disk_free} MB free in /data; a Claude Code update needs about 300 MB"
    else
        ok "Disk: ${disk_free} MB free in /data"
    fi
}

# Claude Code's runtime (Bun) requires AVX on x86-64; hypervisor default CPU
# types mask it, and every claude call then crashes or hangs (#126)
check_cpu() {
    [ "$(uname -m)" = "x86_64" ] || return 0
    if grep -q avx /proc/cpuinfo; then
        ok "CPU: AVX available"
    else
        fail "CPU: AVX missing; Claude Code will hang or crash"
        hint "On a Proxmox/QEMU VM, set the CPU type to 'host', then shut the VM"
        hint "down and start it again (a reboot is not enough)."
    fi
}

check_folders() {
    local dir
    for dir in /data /config /addon_configs /share; do
        if [ -w "$dir" ]; then
            ok "Folder: $dir is writable"
        else
            fail "Folder: $dir is missing or not writable"
        fi
    done
}

# Run it: a libc mismatch leaves an executable that aborts on launch (#112)
check_claude() {
    local path output
    if ! path=$(command -v claude); then
        fail "Claude Code: not found; restart the add-on"
        return
    fi
    if output=$(timeout 30 "$path" --version 2>&1); then
        ok "Claude Code: $output ($path)"
    else
        fail "Claude Code: $path does not run"
        hint "$(printf '%s\n' "$output" | head -n 5)"
    fi
}

check_host() {
    if curl -sS -o /dev/null --connect-timeout 10 --max-time 15 "https://$1"; then
        ok "Network: $1 ($2)"
    else
        fail "Network: cannot reach $1 ($2)"
    fi
}

check_ha_mcp() {
    if [ "$(jq -r .enable_ha_mcp /data/options.json 2>/dev/null)" = "false" ]; then
        return
    fi
    if curl -s -o /dev/null --max-time 5 http://127.0.0.1:9584/up; then
        ok "ha-mcp: running"
    else
        fail "ha-mcp: not running; see the add-on log"
    fi
}

check_resources
check_cpu
check_folders
check_claude
check_host api.anthropic.com "Claude"
check_host claude.ai "login and installation"
check_host downloads.claude.ai "updates"
check_ha_mcp

if [ "$errors" -gt 0 ]; then
    echo "$errors problem(s) found."
    exit 1
fi
echo "All checks passed."

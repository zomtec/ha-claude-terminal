#!/bin/bash

# login-url-watcher — posts the OAuth login URL Claude shows as a Home
# Assistant notification, since the URL wraps in the terminal and is easily
# damaged when copied. Started once by run.sh; polls the local tmux session.

# shellcheck source=login-url.sh
source "$(dirname "$(readlink -f "$0")")/login-url.sh"

NOTIFICATION_ID="claude_login_url"
POLL_INTERVAL="${POLL_INTERVAL:-3}"

is_logged_in() {
    local cred="$HOME/.claude/.credentials.json"
    [ -f "$cred" ] || return 1
    local expires_at
    expires_at=$(jq -r '.claudeAiOauth.expiresAt // empty' "$cred" 2>/dev/null)
    [ -n "$expires_at" ] && [ "$expires_at" -gt "$(($(date +%s) * 1000))" ] 2>/dev/null
}

notify() {
    local url="$1"
    curl -s -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$(jq -n --arg msg "[Click here to authorize Claude Code]($url)

If it doesn't open the right app, copy this link instead:
$url" --arg id "$NOTIFICATION_ID" \
            '{title: "Claude Code login", message: $msg, notification_id: $id}')" \
        http://supervisor/core/api/services/persistent_notification/create >/dev/null 2>&1
}

dismiss() {
    curl -s -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$(jq -n --arg id "$NOTIFICATION_ID" '{notification_id: $id}')" \
        http://supervisor/core/api/services/persistent_notification/dismiss >/dev/null 2>&1
}

# Clear any notification left over from a previous container before the loop
# starts publishing current ones. The login URL's state/PKCE challenge belongs
# to the specific `claude` process that produced it, and Home Assistant's
# persistent notifications outlive the add-on — so a notification surviving a
# restart points at a process that no longer exists, and authorizing against
# it fails every time with no hint that the link is simply dead.
dismiss

last_url=""
notified=0

while true; do
    if tmux has-session -t claude 2>/dev/null; then
        if is_logged_in; then
            if [ "$notified" = "1" ]; then
                dismiss
                # last_url stays: the old URL can still be in the scrollback
                # when the login token expires
                notified=0
            fi
        else
            url=$(find_login_url)
            if [ -n "$url" ] && [ "$url" != "$last_url" ]; then
                notify "$url"
                last_url="$url"
                notified=1
            fi
        fi
    fi
    sleep "$POLL_INTERVAL"
done

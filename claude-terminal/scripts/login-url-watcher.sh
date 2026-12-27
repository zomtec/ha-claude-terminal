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

# Changes with every new login
login_stamp() {
    cksum 2>/dev/null < "$HOME/.claude/.credentials.json" || echo none
}

# Fails when Home Assistant did not take it, e.g. while it is still starting
notify() {
    local url="$1"
    curl -sf -m 10 -X POST \
        -H "Authorization: Bearer ${SUPERVISOR_TOKEN}" \
        -H "Content-Type: application/json" \
        -d "$(jq -n --arg msg "[Click here to authorize Claude Code]($url)

If it doesn't open the right app, copy this link instead:
$url" --arg id "$NOTIFICATION_ID" \
            '{title: "Claude Code login", message: $msg, notification_id: $id}')" \
        http://supervisor/core/api/services/persistent_notification/create >/dev/null 2>&1
}

dismiss() {
    curl -s -m 10 -X POST \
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

# Announced URLs can stay in the scrollback long after the login; never twice
announced=" "
notified=0
stamp=""
missing=0

while true; do
    url=$(find_login_url)

    # /login shows a URL while the old login is still valid, so the
    # notification goes once the saved login has changed
    if [ "$notified" = "1" ] && [ "$(login_stamp)" != "$stamp" ] && is_logged_in; then
        dismiss
        notified=0
    fi

    if [ -z "$url" ]; then
        # Finished or cancelled with Esc. Twice in a row: Claude may just be
        # redrawing. It can show the same URL again later, so forget it.
        missing=$((missing + 1))
        if [ "$missing" -eq 2 ]; then
            [ "$notified" = "0" ] || dismiss
            notified=0
            announced=" "
        fi
    else
        missing=0
        if [[ "$announced" != *" $url "* ]]; then
            stamp=$(login_stamp)
            if notify "$url"; then
                announced+="$url "
                notified=1
            fi
        fi
    fi
    sleep "$POLL_INTERVAL"
done

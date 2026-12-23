#!/bin/bash

# claude-login-url — save the OAuth login URL Claude shows to a file in
# /config, for when neither the Home Assistant notification nor copying from
# the terminal works.

# shellcheck source=login-url.sh
source "$(dirname "$(readlink -f "$0")")/login-url.sh"

OUT="${1:-/config/claude-login-url.txt}"

url=$(find_login_url)

if [ -z "$url" ]; then
    echo "No login URL found in the Claude session." >&2
    echo "Start the login in Claude first (run /login), then run this command again." >&2
    exit 1
fi

printf '%s\n' "$url" > "$OUT"
chmod 600 "$OUT"

echo "Login URL saved to: $OUT"
echo "Open it with the Home Assistant File Editor (or over Samba), copy the"
echo "whole line into your browser, and authorize. Delete the file afterwards."

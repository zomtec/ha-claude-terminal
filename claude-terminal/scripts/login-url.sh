#!/bin/bash
# Sourced by claude-login-url.sh and login-url-watcher.sh.

# Print the most recent OAuth login URL shown in the Claude tmux session.
#
# Claude Code breaks the URL over several lines, sometimes indented or inside
# a border: each line is reduced to its run of URL characters, up to the first
# line that is not all URL. Every pane is searched, because the login can be
# in a second tmux window.
find_login_url() {
    local pane
    for pane in $(tmux list-panes -s -t claude -F '#{pane_id}' 2>/dev/null); do
        tmux capture-pane -p -J -t "$pane" -S -500 2>/dev/null
        echo
    done | awk '
        # Remote Control and doc links are claude.ai URLs too; only an OAuth
        # authorize link counts, checked on the reassembled URL
        function finish() {
            if (url ~ /\/oauth\/authorize/) found = url
            url = ""; collecting = 0
        }
        $0 ~ /https:\/\/(claude\.(com|ai)|console\.anthropic\.com|platform\.claude\.com)\// {
            finish()
            match($0, /https:\/\/[A-Za-z0-9._~:\/?#@!$&()*+,;=%-]*/)
            url = substr($0, RSTART, RLENGTH)
            collecting = 1
            next
        }
        # `claude auth login` prints its prompt right below the URL
        collecting {
            if (match($0, /[A-Za-z0-9._~:\/?#@!$&()*+,;=%-]+/) && substr($0, RSTART + RLENGTH) !~ /[A-Za-z0-9]/) {
                url = url substr($0, RSTART, RLENGTH)
            } else { finish() }
        }
        END { finish(); print found }
    '
}

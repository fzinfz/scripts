#!/usr/bin/env bash
# Script to check last shutdown/reboot event

set -euo pipefail

main() {
    echo "=== Last Shutdown / Reboot Info ==="
    echo

    # Method 1: last command
    if command -v last &>/dev/null; then
        echo "--- last -x (shutdown/reboot records) ---"
        last -x | grep -E 'shutdown|reboot|runlevel' | head -n 5 || true
        echo
    fi

    # Method 2: journalctl
    if command -v journalctl &>/dev/null; then
        echo "--- journalctl --list-boots ---"
        journalctl --list-boots 2>/dev/null || echo "Cannot list boots"
        echo

        echo "--- Last shutdown messages ---"
        journalctl -b -1 -n 20 --no-pager 2>/dev/null | tail -n 20 || echo "Cannot read previous boot"
        echo
    fi

    # Method 3: uptime
    echo "--- Current uptime ---"
    uptime
    echo

    # Method 4: Check for unexpected shutdown (no clean shutdown log)
    if command -v journalctl &>/dev/null; then
        echo "--- Boot / Shutdown summary ---"
        journalctl --list-boots --no-pager 2>/dev/null | while read -r line; do
            echo "$line"
        done
    fi
}

main "$@"

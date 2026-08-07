#!/usr/bin/env bash
# Parse /etc/caddy/Caddyfile and print a markdown table of ports and file_server root paths.

CADDYFILE="/etc/caddy/Caddyfile"

if [[ ! -f "$CADDYFILE" ]]; then
    echo "Error: $CADDYFILE not found" >&2
    exit 1
fi

echo "| port | file_server path |"
echo "|------|------------------|"

awk '
    /^:[0-9]+[[:space:]]*\{/ {
        gsub(/[:{}]/, "")
        port = $1
        next
    }
    port && /^[[:space:]]*root[[:space:]]+\*[[:space:]]+/ {
        sub(/^[[:space:]]*root[[:space:]]+\*[[:space:]]+/, "")
        sub(/[[:space:]]*$/, "")
        path = $0
        printf "| %s | %s |\n", port, path
        port = ""
    }
' "$CADDYFILE"

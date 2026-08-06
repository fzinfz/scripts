#!/usr/bin/env bash
set -euo pipefail

. /data/conf/haos/init.sh

OUT_DIR="/data/conf/haos/automation"

curl -sS \
  -H "Authorization: Bearer $HAOS_TOKEN" \
  -H "Content-Type: application/json" \
  "$HAOS_HOST/api/config"

echo

mkdir -p "$OUT_DIR"

# Collect automation numeric ids from the states API
ids=$(curl -sS \
  -H "Authorization: Bearer $HAOS_TOKEN" \
  -H "Content-Type: application/json" \
  "$HAOS_HOST/api/states" |
  python3 -c '
import json, sys
for s in json.load(sys.stdin):
    if s["entity_id"].startswith("automation."):
        aid = s["attributes"].get("id")
        if aid:
            print(aid)
')

if [ -z "$ids" ]; then
  echo "No automations found." >&2
  exit 1
fi

for id in $ids; do
  body=$(curl -sS \
    -H "Authorization: Bearer $HAOS_TOKEN" \
    -H "Content-Type: application/json" \
    "$HAOS_HOST/api/config/automation/config/$id")

  # Name file after the alias (slugified), fall back to the id
  name=$(printf '%s' "$body" | python3 -c '
import json, re, sys
d = json.load(sys.stdin)
alias = d.get("alias") or d["id"]
slug = re.sub(r"[^a-z0-9]+", "_", alias.lower()).strip("_")
print(slug or d["id"])
')

  printf '%s' "$body" | python3 -m json.tool >"$OUT_DIR/$name.json"
  echo "saved: $OUT_DIR/$name.json"
done

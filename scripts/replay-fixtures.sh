#!/bin/bash
# Replays fixtures/*.json then fixtures/synthetic/*.json (name order) to a running server.
# Held events (PermissionRequest, AskUserQuestion) are skipped unless --held is given;
# with --held they are sent in the background so this script does not block.
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

HELD=0
[ "${1:-}" = "--held" ] && HELD=1

PORT="${HUDDLE_PORT:-47821}"
URL="http://127.0.0.1:${PORT}/hook"
shopt -s nullglob
files=(fixtures/*.json fixtures/synthetic/*.json)
if [ ${#files[@]} -eq 0 ]; then
    echo "no fixtures"
    exit 0
fi

for f in "${files[@]}"; do
    if grep -qE '"hook_event_name" *: *"PermissionRequest"|"tool_name" *: *"AskUserQuestion"' "$f"; then
        if [ "$HELD" = 1 ]; then
            curl -s -o /dev/null --max-time 600 -X POST "$URL" -H 'Content-Type: application/json' --data-binary "@${f}" >/dev/null 2>&1 &
            echo "held: $f (pending in app)"
        else
            echo "$f: skipped (held; use --held)"
        fi
        continue
    fi
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 \
        -X POST "$URL" -H 'Content-Type: application/json' --data-binary "@${f}" || true)
    if [ -z "$code" ] || [ "$code" = "000" ]; then
        echo "$f: request failed or timed out"
    else
        echo "$f: HTTP $code"
    fi
done

#!/usr/bin/env bash
# Posix-ish: works on bash 3.2+ (macOS) and modern bash (Linux).
# Reads Claude Code Stop-hook JSON from stdin, pushes a notification to ntfy.

set +e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG="$SCRIPT_DIR/config.json"

TOPIC="${NTFY_TOPIC:-}"
SERVER="${NTFY_SERVER:-}"

if command -v jq >/dev/null 2>&1 && [ -f "$CONFIG" ]; then
    [ -z "$TOPIC" ]  && TOPIC=$(jq -r '.topic  // empty' < "$CONFIG" 2>/dev/null)
    [ -z "$SERVER" ] && SERVER=$(jq -r '.server // empty' < "$CONFIG" 2>/dev/null)
fi
[ -z "$SERVER" ] && SERVER='https://ntfy.sh'

if [ -z "$TOPIC" ]; then
    echo "[notify] NTFY_TOPIC not set and config.json missing topic; skipping." >&2
    exit 0
fi

if ! command -v jq >/dev/null 2>&1; then
    echo "[notify] jq is required (brew install jq / apt install jq)." >&2
    exit 0
fi

INPUT=$(cat)

STOP_ACTIVE=$(printf '%s' "$INPUT" | jq -r '.stop_hook_active // false' 2>/dev/null)
[ "$STOP_ACTIVE" = "true" ] && exit 0

DEVICE=$(hostname -s 2>/dev/null || hostname)
CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty' 2>/dev/null)
[ -z "$CWD" ] && CWD=$(pwd)
PROJECT=$(basename "$CWD")

EVENT=$(printf '%s' "$INPUT" | jq -r '.hook_event_name // "Stop"' 2>/dev/null)
TRANSCRIPT=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)

PRIORITY=""
EXTRA_TAG=""
SUMMARY=""

if [ "$EVENT" = "Notification" ]; then
    # Skip idle_prompt — fires N seconds after Stop and duplicates it; only
    # permission_prompt is actually-blocking and worth the extra buzz.
    NOTIF_TYPE=$(printf '%s' "$INPUT" | jq -r '.notification_type // empty' 2>/dev/null)
    [ "$NOTIF_TYPE" = "idle_prompt" ] && exit 0
    SUMMARY=$(printf '%s' "$INPUT" | jq -r '.message // "Waiting for your input"' 2>/dev/null)
    EXTRA_TAG="warning"
    PRIORITY="4"
else
    if [ -n "$TRANSCRIPT" ] && [ -f "$TRANSCRIPT" ]; then
        SUMMARY=$(jq -r '
            select(.type=="user" and .message.role=="user") |
            .message.content |
            if type=="string" then .
            elif type=="array" then
                (map(select(.type=="text") | .text) | join(" "))
            else empty end
        ' < "$TRANSCRIPT" 2>/dev/null | awk 'NF' | tail -1)
    fi
    [ -z "$SUMMARY" ] && SUMMARY="Task complete"
fi

SUMMARY=$(printf '%s' "$SUMMARY" | tr '\n\r\t' '   ' | sed 's/  */ /g')
if [ ${#SUMMARY} -gt 240 ]; then
    SUMMARY="${SUMMARY:0:237}..."
fi

# Per-session emoji: hash session_id into a fixed palette.
EMOJIS=(rocket dolphin octopus owl penguin fox_face panda_face koala \
        unicorn_face dragon_face crab whale butterfly bee mushroom cactus \
        cherries pineapple avocado peach coffee beer cake pizza \
        balloon crown gem comet rainbow volcano ferris_wheel tent)
TAGS_JSON="[]"
SESSION_ID=$(printf '%s' "$INPUT" | jq -r '.session_id // empty' 2>/dev/null)
TAG_LIST=()
if [ -n "$SESSION_ID" ]; then
    HEX=$(printf '%s' "$SESSION_ID" | tr -d '-' | cut -c1-8)
    IDX=$(( 0x$HEX % ${#EMOJIS[@]} ))
    TAG_LIST+=("${EMOJIS[$IDX]}")
fi
[ -n "$EXTRA_TAG" ] && TAG_LIST+=("$EXTRA_TAG")
if [ ${#TAG_LIST[@]} -gt 0 ]; then
    TAGS_JSON=$(printf '%s\n' "${TAG_LIST[@]}" | jq -Rnc '[inputs]')
fi

PAYLOAD=$(jq -nc \
    --arg topic    "$TOPIC" \
    --arg title    "[$DEVICE] $PROJECT" \
    --arg message  "$SUMMARY" \
    --arg click    "file://$CWD" \
    --argjson tags "$TAGS_JSON" \
    --arg priority "$PRIORITY" \
    '{topic:$topic, title:$title, message:$message, click:$click}
     + (if ($tags|length) > 0 then {tags:$tags} else {} end)
     + (if $priority != "" then {priority:($priority|tonumber)} else {} end)')

curl -fsS -m 5 -X POST \
    -H 'Content-Type: application/json; charset=utf-8' \
    -d "$PAYLOAD" \
    "$SERVER" >/dev/null 2>&1 \
    || echo "[notify] push failed" >&2

exit 0

#!/bin/bash
# Display the output of the last MiMo session

SESSIONS_DIR="/root/.local/share/mimocode/memory/sessions"

if [ ! -d "$SESSIONS_DIR" ]; then
    echo "Error: Sessions directory not found at $SESSIONS_DIR"
    exit 1
fi

# Find the most recent session directory by modification time
LAST_SESSION=$(ls -dt "$SESSIONS_DIR"/ses_* 2>/dev/null | head -1)

if [ -z "$LAST_SESSION" ]; then
    echo "Error: No sessions found"
    exit 1
fi

SESSION_ID=$(basename "$LAST_SESSION")
CHECKPOINT_FILE="$LAST_SESSION/checkpoint.md"

if [ ! -f "$CHECKPOINT_FILE" ]; then
    echo "Error: No checkpoint file found for session $SESSION_ID"
    exit 1
fi

ls -l "$CHECKPOINT_FILE"
echo "=== Last MiMo Session: $SESSION_ID ==="
echo ""
cat "$CHECKPOINT_FILE"

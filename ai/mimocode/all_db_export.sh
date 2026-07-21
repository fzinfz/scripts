#!/bin/bash
# Export MiMo database chats as text

DB_PATH="/root/.local/share/mimocode/mimocode.db"
OUTPUT_DIR="/tmp/mimo_export_$(date +%Y%m%d_%H%M%S)"

if [ ! -f "$DB_PATH" ]; then
    echo "Error: Database not found at $DB_PATH"
    exit 1
fi

mkdir -p "$OUTPUT_DIR"

# Export all sessions
echo "Exporting MiMo chats to $OUTPUT_DIR"
echo ""

# Get all session IDs
SESSION_IDS=$(sqlite3 "$DB_PATH" "SELECT id FROM session ORDER BY time_created DESC")

for session_id in $SESSION_IDS; do
    # Get session info
    title=$(sqlite3 "$DB_PATH" "SELECT title FROM session WHERE id = '$session_id'")
    created_time=$(sqlite3 "$DB_PATH" "SELECT datetime(time_created/1000, 'unixepoch', 'localtime') FROM session WHERE id = '$session_id'")
    
    # Skip checkpoint-writer sessions
    if [[ "$title" == checkpoint-writer:* ]]; then
        continue
    fi
    
    # Create safe filename - remove special chars, limit length
    safe_title=$(echo "$title" | tr -cd 'a-zA-Z0-9 -' | tr ' ' '_' | head -c 50)
    # If title is empty or too short, use a generic name
    if [ -z "$safe_title" ] || [ ${#safe_title} -lt 3 ]; then
        safe_title="session"
    fi
    filename="${OUTPUT_DIR}/${safe_title}_${session_id}.txt"
    
    echo "Exporting: $title ($session_id)"
    
    {
        echo "========================================"
        echo "Session: $session_id"
        echo "Title: $title"
        echo "Created: $created_time"
        echo "========================================"
        echo ""
        
        # Get all messages for this session in order
        sqlite3 "$DB_PATH" "
        SELECT 
            json_extract(m.data, '$.role') as role,
            json_extract(p.data, '$.type') as part_type,
            json_extract(p.data, '$.text') as text,
            json_extract(p.data, '$.tool') as tool_name,
            json_extract(p.data, '$.state.input.command') as tool_command,
            json_extract(p.data, '$.state.output') as tool_output
        FROM message m
        JOIN part p ON p.message_id = m.id
        WHERE m.session_id = '$session_id'
        ORDER BY m.time_created, p.time_created
        " | while IFS='|' read -r role part_type text tool_name tool_command tool_output; do
            case "$part_type" in
                text)
                    if [ -n "$text" ]; then
                        if [ "$role" = "user" ]; then
                            echo "USER: $text"
                            echo ""
                        elif [ "$role" = "assistant" ]; then
                            echo "ASSISTANT: $text"
                            echo ""
                        fi
                    fi
                    ;;
                tool)
                    if [ -n "$tool_name" ]; then
                        echo "  TOOL CALL: $tool_name"
                        if [ -n "$tool_command" ]; then
                            echo "  Command: $tool_command"
                        fi
                        if [ -n "$tool_output" ]; then
                            # Truncate long outputs
                            if [ ${#tool_output} -gt 500 ]; then
                                echo "  Output (truncated): ${tool_output:0:500}..."
                            else
                                echo "  Output: $tool_output"
                            fi
                        fi
                        echo ""
                    fi
                    ;;
            esac
        done
        
        echo ""
        echo "========================================"
        echo "END OF SESSION"
        echo "========================================"
    } > "$filename"
    
done

echo ""
echo "Export complete. Files saved to: $OUTPUT_DIR"
echo "Total sessions exported: $(ls -1 "$OUTPUT_DIR"/*.txt 2>/dev/null | wc -l)"

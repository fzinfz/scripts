#!/bin/bash
# Export a single MiMo session - interactive selection

DB_PATH="/root/.local/share/mimocode/mimocode.db"

if [ ! -f "$DB_PATH" ]; then
    echo "Error: Database not found at $DB_PATH"
    exit 1
fi

# Get last 10 sessions
echo "Last 10 MiMo sessions:"
echo "========================"

sessions=()
i=1
while IFS=$'\t' read -r id title time; do
    sessions+=("$id")
    printf "%2d) %-60s [%s]\n" "$i" "${title:0:60}" "$time"
    i=$((i + 1))
done < <(sqlite3 -separator $'\t' "$DB_PATH" "
    SELECT id, title, datetime(time_created/1000, 'unixepoch', 'localtime')
    FROM session
    WHERE title NOT LIKE 'checkpoint-writer:%'
    ORDER BY time_created DESC
    LIMIT 10
")

echo ""
read -p "Select session (1-${#sessions[@]}): " choice

# Validate choice
if ! [[ "$choice" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt ${#sessions[@]} ]; then
    echo "Invalid selection"
    exit 1
fi

session_id="${sessions[$((choice - 1))]}"
output_file="/tmp/${session_id}.txt"

echo "Exporting session $session_id to $output_file..."

{
    # Session header
    title=$(sqlite3 "$DB_PATH" "SELECT title FROM session WHERE id = '$session_id'")
    created=$(sqlite3 "$DB_PATH" "SELECT datetime(time_created/1000, 'unixepoch', 'localtime') FROM session WHERE id = '$session_id'")

    echo "========================================"
    echo "Session: $session_id"
    echo "Title: $title"
    echo "Created: $created"
    echo "========================================"
    echo ""

    # Get all messages for this session in order
    # Use tab separator; replace newlines with \n literal to preserve them through read
    sqlite3 -separator $'\t' "$DB_PATH" "
    SELECT
        json_extract(m.data, '$.role'),
        json_extract(p.data, '$.type'),
        replace(replace(json_extract(p.data, '$.text'), char(10), '\n'), char(13), ''),
        json_extract(p.data, '$.tool'),
        replace(json_extract(p.data, '$.state.input.command'), char(10), '\n'),
        json_extract(p.data, '$.state.output')
    FROM message m
    JOIN part p ON p.message_id = m.id
    WHERE m.session_id = '$session_id'
    ORDER BY m.time_created, p.time_created
    " | while IFS=$'\t' read -r role part_type text tool_name tool_command tool_output; do
        # Restore newlines from literal \n
        text="${text//\\n/$'\n'}"
        tool_command="${tool_command//\\n/$'\n'}"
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
} > "$output_file"

echo "Exported to: $output_file"
echo "Size: $(wc -c < "$output_file") bytes"

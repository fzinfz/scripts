#!/usr/bin/env bash
# Scan top 10 lines of all .sh files under ../ recursively
# Add $(dirname "${BASH_SOURCE[0]}") prefix to source/. lines if missing

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BASE_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"

FIX_MODE=false
[[ "$1" == "--fix" ]] && FIX_MODE=true

count_bad=0
count_fixed=0

while IFS= read -r -d '' shfile; do
    # Read top 10 lines
    line_num=0
    while IFS= read -r line; do
        ((line_num++))
        [[ $line_num -gt 10 ]] && break

        # Match source or . lines (sourcing scripts)
        # Patterns: "source xxx", ". xxx" (dot-space-path)
        if [[ "$line" =~ ^[[:space:]]*(source|\.)[[:space:]]+(.*) ]]; then
            cmd="${BASH_REMATCH[1]}"
            src_path="${BASH_REMATCH[2]}"
            # Strip trailing comments / whitespace
            src_path="${src_path%%[[:space:]]#*}"
            src_path="${src_path%"${src_path##*[![:space:]]}"}"

            # Skip if already contains BASH_SOURCE
            if [[ "$src_path" == *'BASH_SOURCE'* ]]; then
                continue
            fi

            # Skip absolute paths
            if [[ "$src_path" == /* ]]; then
                continue
            fi

            # Skip lines with shell operators / redirections (complex expressions, not simple source)
            # e.g. ". ./init.sh &>/dev/null || source ...", "source activate $1"
            if [[ "$src_path" =~ [\|\&\<\>\;] || "$src_path" == *'$('* ]]; then
                continue
            fi

            # Skip if src_path contains positional/variable args (e.g. "source activate $1")
            if [[ "$src_path" =~ \$[0-9@*] ]]; then
                continue
            fi

            # This is a problematic line — relative path without BASH_SOURCE
            ((count_bad++))
            rel="${shfile#"$BASE_DIR"/}"
            echo "[$rel:$line_num] $line"

            if $FIX_MODE; then
                # Build the fixed line: prepend $(dirname "${BASH_SOURCE[0]}")/
                # Preserve leading whitespace
                leading="${line%%[![:space:]]*}"
                new_line="${leading}${cmd} \"\$(dirname \"\${BASH_SOURCE[0]}\")\"/${src_path}"
                # Use awk to avoid shell double-quote escaping issues with sed
                awk -v nline="$new_line" 'NR==line_num{$0=nline}1' line_num="$line_num" "$shfile" > "${shfile}.tmp" && mv "${shfile}.tmp" "$shfile"
                ((count_fixed++))
                echo "  -> FIXED: $new_line"
            fi
        fi
    done < "$shfile"
done < <(find "$BASE_DIR" -name '*.sh' -type f -print0 | sort -z)

echo ""
echo "=== Summary ==="
echo "Files scanned: $(find "$BASE_DIR" -name '*.sh' -type f | wc -l)"
echo "Bad source lines found: $count_bad"
$FIX_MODE && echo "Fixed: $count_fixed"
echo ""
if ! $FIX_MODE && [[ $count_bad -gt 0 ]]; then
    echo "Run with --fix to auto-fix the above lines."
fi

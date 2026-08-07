#!/usr/bin/env bash
set -euo pipefail

git_dir="${1:-.}"

cd "$git_dir"

if ! git rev-parse --git-dir > /dev/null 2>&1; then
    echo "Error: $git_dir is not a git repository."
    exit 1
fi

# Emit a JSON-quoted, escaped string for the given value
json_escape() {
    local s=$1
    s=${s//\\/\\\\}
    s=${s//\"/\\\"}
    printf '"%s"' "$s"
}

echo "=================================="
echo "Git Repository Analysis"
echo "Path: $(pwd)"
echo "Remote: $(git remote get-url origin 2>/dev/null || echo 'N/A')"
echo "=================================="
echo ""

# 1. Branches and commits per branch
echo "--- Branches ---"
branches_json=""
while read -r branch; do
    count=$(git rev-list --count "$branch" 2>/dev/null || echo 0)
    echo "$branch: $count commits"
    branches_json+="{\"name\":$(json_escape "$branch"),\"commits\":$count},"
done < <(git branch -a | sed 's/^[* ]*//' | grep -v 'HEAD ->' | sort -u)
branches_json="[${branches_json%,}]"
echo ""

# 2. Commits per year
echo "--- Commits Per Year ---"
git log --pretty=format:'%ad' --date=short | cut -d'-' -f1 | sort | uniq -c | sort -rn | awk '{print $2 ": " $1 " commits"}' | sort
commits_year_json=$(git log --pretty=format:'%ad' --date=short | cut -d'-' -f1 | sort | uniq -c | awk '{printf "%s\"%s\":%s", sep, $2, $1; sep=","}')
commits_year_json="{${commits_year_json}}"
echo ""

# 3. Total code lines
echo "--- Total Code Lines ---"
total_lines=$(git ls-files | xargs -I {} sh -c 'git show HEAD:"{}" 2>/dev/null | wc -l' | awk '{s+=$1} END {print s+0}')
echo "Total lines in tracked files: $total_lines"

all_lines=$( { git ls-files; git ls-files --others --exclude-standard; } | xargs -I {} sh -c 'cat "{}" 2>/dev/null | wc -l' | awk '{s+=$1} END {print s+0}')
echo "Total lines in tracked + untracked (non‑ignored): $all_lines"
echo

# 4. Additions and Deletions (all history)
echo "--- Additions & Deletions of git log (all time) ---"
stats=$(git log --no-merges --pretty=tformat: --numstat | awk '
NF==3 {
    add+=$1; del+=$2
}
END {
    print "Additions: " add
    print "Deletions: " del
    print "add - del: " add-del
}')
echo "$stats"
read add_total del_total < <(git log --no-merges --pretty=tformat: --numstat | awk 'NF==3 { add+=$1; del+=$2 } END { print add+0, del+0 }')
echo ""

# 5. Additions and Deletions (by year)
echo "--- Additions & Deletions of git log (by year) ---"
git log --no-merges --pretty=format:'%ad' --date=short --numstat | awk '
NF==1 { year=substr($1,1,4) }
NF==3 { add[year]+=$1; del[year]+=$2 }
END {
    for (y in add) {
        printf "%s : +%d \t -%d \t = \t (%d)\n", y, add[y], del[y], add[y]-del[y]
    }
}' | sort

year_stats_json=$(git log --no-merges --pretty=format:'%ad' --date=short --numstat | awk '
NF==1 { year=substr($1,1,4) }
NF==3 { add[year]+=$1; del[year]+=$2 }
END {
    sep=""
    for (y in add) {
        printf "%s\"%s\":{\"additions\":%d,\"deletions\":%d,\"net\":%d}", sep, y, add[y], del[y], add[y]-del[y]
        sep=","
    }
}')
year_stats_json="{${year_stats_json}}"

# 6. Export analysis as JSON
folder_name=$(basename "$(pwd)")
ts=$(date +%Y%m%d_%H%M%S)
out_dir="/tmp/git_analyzer"
mkdir -p "$out_dir"
out_file="$out_dir/${folder_name}_${ts}.json"
remote=$(git remote get-url origin 2>/dev/null || echo '')

cat > "$out_file" <<EOF
{
  "path": $(json_escape "$(pwd)"),
  "remote": $(json_escape "$remote"),
  "branches": $branches_json,
  "commits_per_year": $commits_year_json,
  "total_lines_tracked": $total_lines,
  "total_lines_all": $all_lines,
  "additions_deletions_total": {
    "additions": $add_total,
    "deletions": $del_total,
    "net": $((add_total - del_total))
  },
  "additions_deletions_by_year": $year_stats_json
}
EOF

echo ""
echo "JSON exported to: $out_file"
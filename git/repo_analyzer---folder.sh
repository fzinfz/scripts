#!/usr/bin/env bash
set -euo pipefail

git_dir="${1:-.}"

cd "$git_dir"

if ! git rev-parse --git-dir > /dev/null 2>&1; then
    echo "Error: $git_dir is not a git repository."
    exit 1
fi

echo "=================================="
echo "Git Repository Analysis"
echo "Path: $(pwd)"
echo "Remote: $(git remote get-url origin 2>/dev/null || echo 'N/A')"
echo "=================================="
echo ""

# 1. Branches and commits per branch
echo "--- Branches ---"
git branch -a | sed 's/^[* ]*//' | grep -v 'HEAD ->' | sort -u | while read -r branch; do
    count=$(git rev-list --count "$branch" 2>/dev/null || echo 0)
    echo "$branch: $count commits"
done
echo ""

# 2. Commits per year
echo "--- Commits Per Year ---"
git log --pretty=format:'%ad' --date=short | cut -d'-' -f1 | sort | uniq -c | sort -rn | awk '{print $2 ": " $1 " commits"}' | sort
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

 
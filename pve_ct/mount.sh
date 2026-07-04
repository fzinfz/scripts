. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

echo_script_header

# Print mount points of all CTs
echo_info "Mount points of all containers:"
for ct in $(pct list 2>/dev/null | tail -n +2 | awk '{print $1}'); do
    echo_yellow "--- CT $ct ---"
    pct config $ct 2>/dev/null | grep -P 'mp\d+' || echo "  (no mountpoints)"
done
echo

# Ask which folder to mount, default: /data
q "Which folder to mount? (default: /data)" mount_folder
mount_folder=${mount_folder:-/data}

# Validate folder exists
[ -d "$mount_folder" ] || exit_err "Folder not found: $mount_folder"

# pct list, let user select 1, auto select if only 1
echo_info "Getting container list..."
mapfile -t ct_lines < <(pct list 2>/dev/null | tail -n +2)

if [ ${#ct_lines[@]} -eq 0 ]; then
    exit_err "No containers found"
elif [ ${#ct_lines[@]} -eq 1 ]; then
    ct_id=$(echo "${ct_lines[0]}" | awk '{print $1}')
    echo_info "Auto-selected container: $ct_id"
else
    for i in "${!ct_lines[@]}"; do
        printf '[%s] %s\n' "$i" "${ct_lines[i]}"
    done
    q "Please input container index:" idx
    [[ $idx =~ [0-9]+ ]] || exit_err non-num
    ct_id=$(echo "${ct_lines[idx]}" | awk '{print $1}')
fi

echo_info "Selected container: $ct_id"

# find next available mountpoint number
existing_mps=$(pct config $ct_id 2>/dev/null | grep -oP 'mp\d+' | sort -u)
mp_num=0
while echo "$existing_mps" | grep -q "mp$mp_num"; do
    mp_num=$((mp_num + 1))
done

echo_info "Using mountpoint: mp$mp_num, path in container: $mount_folder"

# mount the folder to selected ct
run pct set $ct_id -mp$mp_num $mount_folder,mp=$mount_folder
echo_success "Mounted $mount_folder to CT $ct_id at mp$mp_num"

run pct exec $ct_id -- df -h

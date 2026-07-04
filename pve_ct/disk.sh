. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

# check_pvesm_status()
# Show PVE storage status via pvesm.
check_pvesm_status(){
    echo_title "PVE Storage Status (pvesm status)"
    if cmd pvesm; then
        run pvesm status
    else
        echo_warn "pvesm not found - not a PVE host?"
    fi
}

# check_lvm_overview()
# Show LVM physical volumes, volume groups summary.
check_lvm_overview(){
    echo_title "LVM Physical Volumes"
    cmd pvs && run "pvs --units g -o pv_name,vg_name,pv_size,pv_free,pv_used --noheadings --separator '|'" | \
        awk -F'|' 'BEGIN{printf "%-30s %-20s %10s %10s %10s\n","PV","VG","Size(G)","Free(G)","Used(G)"; 
                          printf "%-30s %-20s %10s %10s %10s\n","---","---","-------","-------","-------"}
                   {gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$2); gsub(/^ +| +$/,"",$3); gsub(/^ +| +$/,"",$4); gsub(/^ +| +$/,"",$5);
                    printf "%-30s %-20s %10s %10s %10s\n",$1,$2,$3,$4,$5}'

    echo
    echo_title "LVM Volume Groups"
    cmd vgs && run "vgs --units g -o vg_name,vg_size,vg_free,lv_count,pv_count --noheadings --separator '|'" | \
        awk -F'|' 'BEGIN{printf "%-25s %12s %12s %8s %8s\n","VG","Size(G)","Free(G)","#LV","#PV";
                          printf "%-25s %12s %12s %8s %8s\n","---","-------","-------","---","---"}
                   {gsub(/^ +| +$/,"",$1); gsub(/^ +| +$/,"",$2); gsub(/^ +| +$/,"",$3); gsub(/^ +| +$/,"",$4); gsub(/^ +| +$/,"",$5);
                    printf "%-25s %12s %12s %8s %8s\n",$1,$2,$3,$4,$5}'
}

# check_lvm_assigned()
# List all LVM logical volumes with size and type (thin/thick, VM/CT disk).
check_lvm_assigned(){
    echo_title "LVM Logical Volumes (Assigned to VMs/CTs)"
    if ! cmd lvs; then
        echo_warn "lvs not available"
        return
    fi

    run "lvs --units g -o lv_name,vg_name,lv_size,pool_lv,lv_attr,data_lv,metadata_lv --noheadings --separator '|' --sort vg_name,lv_name" | \
        awk -F'|' '
        BEGIN {
            printf "%-35s %-18s %10s %-15s %-12s\n","LV","VG","Size(G)","Pool","Attr"
            printf "%-35s %-18s %10s %-15s %-12s\n","---","---","-------","----","----"
        }
        {
            for(i=1;i<=NF;i++) gsub(/^ +| +$/,"",$i)
            lv=$1; vg=$2; size=$3; pool=$4; attr=$5
            # Skip internal thin pool metadata/data LVs
            if (lv ~ /^\[/) next
            printf "%-35s %-18s %10s %-15s %-12s\n",lv,vg,size,(pool==""?"-":pool),attr
        }'
}

# check_ct_real_usage()
# For each running CT, get real disk usage via pct exec df.
check_ct_real_usage(){
    echo_title "CT Real Disk Usage (inside containers)"
    if ! cmd pct; then
        echo_warn "pct not available"
        return
    fi

    local running_cts
    running_cts=$(pct list 2>/dev/null | tail -n +2 | awk '$2=="running"{print $1, $3}')

    if [ -z "$running_cts" ]; then
        echo_info "No running CTs found"
        return
    fi

    printf "%-8s %-20s %-15s %10s %10s %8s\n" "VMID" "Hostname" "Mount" "Size" "Used" "Use%"
    printf "%-8s %-20s %-15s %10s %10s %8s\n" "----" "--------" "-----" "----" "----" "----"

    while read -r vmid hostname; do
        pct exec "$vmid" -- df -h --output=source,target,size,used,pcent -x tmpfs -x devtmpfs 2>/dev/null | \
            tail -n +2 | \
            awk -v vmid="$vmid" -v host="$hostname" '{
                printf "%-8s %-20s %-15s %10s %10s %8s\n", vmid, host, $2, $3, $4, $5
            }'
    done <<< "$running_cts"
}

# check_storage_summary()
# Summarize: total LVM capacity, assigned to VMs/CTs, and real usage.
check_storage_summary(){
    echo_title "Storage Summary"

    # VG total / used / free
    if cmd vgs; then
        echo_info "Volume Group Summary:"
        vgs --units g --noheadings --nosuffix -o vg_name,vg_size,vg_free 2>/dev/null | while read -r vg size free; do
            vg=$(echo "$vg" | xargs)
            size=$(echo "$size" | xargs)
            free=$(echo "$free" | xargs)
            local used=$(awk "BEGIN{printf \"%.2f\", $size - $free}")
            local pct=$(awk "BEGIN{printf \"%.1f\", ($size - $free) / $size * 100}")
            printf "  VG %-20s  Total: %10sG  Used: %10sG  Free: %10sG  (%.1s%%)\n" \
                "$vg" "$size" "$used" "$free" "$pct"
        done
    fi

    echo

    # Thin pool usage (if any)
    if cmd lvs; then
        local thin_pools
        thin_pools=$(lvs --noheadings -o lv_name,vg_name,lv_size,data_percent,metadata_percent --separator '|' 2>/dev/null | grep -E '\|.*\|.*\|[0-9]')
        if [ -n "$thin_pools" ]; then
            echo_info "Thin Pool Usage:"
            printf "  %-25s %-15s %10s %12s %15s\n" "Pool","VG","Size(G)","Data(%)","Metadata(%)"
            printf "  %-25s %-15s %10s %12s %15s\n" "----","---","-------","-----","---------"
            echo "$thin_pools" | while IFS='|' read -r lv vg size data meta; do
                lv=$(echo "$lv" | xargs); vg=$(echo "$vg" | xargs); size=$(echo "$size" | xargs)
                data=$(echo "$data" | xargs); meta=$(echo "$meta" | xargs)
                [ -z "$data" ] && data="-"
                [ -z "$meta" ] && meta="-"
                printf "  %-25s %-15s %10s %12s %15s\n" "$lv" "$vg" "$size" "$data" "$meta"
            done
        fi
    fi

    echo

    # Assigned vs Real usage per CT
    if cmd pct && cmd lvs; then
        echo_info "CT Assigned vs Real Usage:"
        printf "  %-8s %-20s %12s %12s %8s\n" "VMID" "Hostname" "Assigned(G)","RealUsed(G)","Use%"
        printf "  %-8s %-20s %12s %12s %8s\n" "----" "--------" "----------" "----------" "----"

        pct list 2>/dev/null | tail -n +2 | awk '$2=="running"{print $1, $3}' | while read -r vmid hostname; do
            # Get assigned rootfs size from LVM (look for vm-<vmid>-disk-*)
            local assigned
            assigned=$(lvs --units g --noheadings -o lv_name,lv_size 2>/dev/null | \
                       grep "vm-${vmid}-" | awk '{gsub(/G/,"",$2); print $2}' | paste -sd+ | bc 2>/dev/null)
            assigned=${assigned:-N/A}

            # Get real used from inside CT
            local real_used
            real_used=$(pct exec "$vmid" -- df -BG --total -x tmpfs -x devtmpfs 2>/dev/null | \
                        tail -1 | awk '{gsub(/G/,"",$3); print $3}')
            real_used=${real_used:-N/A}

            # Calculate use%
            local use_pct="N/A"
            if [[ "$assigned" =~ ^[0-9.]+$ ]] && [[ "$real_used" =~ ^[0-9.]+$ ]] && [ "$(awk "BEGIN{print ($assigned>0)}")" = "1" ]; then
                use_pct=$(awk "BEGIN{printf \"%.1f\", $real_used / $assigned * 100}")
            fi

            printf "  %-8s %-20s %12s %12s %8s\n" "$vmid" "$hostname" "$assigned" "$real_used" "$use_pct"
        done
    fi
}

run_if_shell

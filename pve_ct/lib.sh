#!/bin/bash
# pve_ct shared library
# Usage: . /path/to/pve_ct/lib.sh

. "$(dirname "${BASH_SOURCE[0]}")"/../linux/init.sh

# Default PVE CT template storage and dirs
STORAGE="${STORAGE:-local}"
TEMPLATE_DIR="/var/lib/vz/template/cache"
BRIDGE="${BRIDGE:-vmbr0}"

check_pct(){
    (! command -v /usr/sbin/pct >/dev/null 2>&1) && return 1
}

# get_ids_by_name_grep(name)
# Search pct list output by hostname (column "name") using grep, return the vmid.
# Args:
#   $1 - Container hostname (or partial match) to search
# Returns:
#   Prints the vmid of the first matching container, or empty string if not found.
# Usage:
#   vmid=$(get_ids_by_name_grep "openwrt")
#   [ -n "$vmid" ] && echo "found: $vmid"
get_ids_by_name_grep() {
    local name="$1"
    pct list | grep "$name" >&2
    echo_tip "get_ids_by_name_grep <pattern> | xargs -n1 pct destroy" >&2
    [ -z "$name" ] && { echo_error "get_id_by_name_grep: name argument required"; return 1; }
    pct list 2>/dev/null | tail -n +2 | grep "$name" | awk '{print $1}'
}

# get_next_ct_id()
# Find the next available CT ID (max existing ID + 1).
# Prompts user to accept or override.
# Sets global: CT_ID
get_next_ct_id() {
    local max_id
    max_id=$(pct list 2>/dev/null | tail -n +2 | awk '{print $1}' | sort -n | tail -1)
    max_id=${max_id:-0}
    local ct_id_default=$((max_id + 1))
    q "Using CT ID: ${ct_id_default} (press Enter to accept or type new)" CT_ID
    CT_ID=${CT_ID:-$ct_id_default}
    echo_info "Using CT ID: ${CT_ID}"
}

# create_ct(ct_id, storage, template_name, hostname, bridge, memory, swap, cores, rootfs_size)
# Create a PVE container with common default options.
# Args:
#   $1 - CT ID
#   $2 - PVE storage name
#   $3 - Template filename (e.g. openwrt-25.12-amd64.tar.xz)
#   $4 - Container hostname
#   $5 - Bridge interface (e.g. vmbr0)
#   $6 - Memory in MB   (default: 256)
#   $7 - Swap in MB     (default: 64)
#   $8 - CPU cores      (default: 1)
#   $9 - RootFS size GB (default: 8)
create_ct() {
    local ct_id="$1"
    local storage="$2"
    local template_name="$3"
    local hostname="$4"
    local bridge="${5:-vmbr0}"
    local memory="${6:-256}"
    local swap="${7:-64}"
    local cores="${8:-2}"
    local rootfs_size="${9:-8}"

    echo_title "Creating CT ${ct_id} (${hostname})..."
    run pct create "$ct_id" "${storage}:vztmpl/${template_name}" \
        --hostname "$hostname" \
        --memory "$memory" \
        --swap "$swap" \
        --cores "$cores" \
        --rootfs "local-lvm:${rootfs_size}" \
        --net0 "name=eth0,bridge=${bridge},ip=dhcp,type=veth,firewall=0,tag=10" \
        --net1 "name=eth1,bridge=${bridge},ip=dhcp,type=veth,firewall=0,tag=11" \
        --unprivileged 1 \
        --features nesting=1 \
        --ostype unmanaged \
        --onboot 1 \
        --arch amd64 \
        --start 0

    [ $? -eq 0 ] && echo_success "CT ${ct_id} created successfully" ; \
    echo; pct config ${CT_ID}; echo \
    || exit_err "CT creation failed"
}

# wget_rootfs(url, dest_path)
# Download a rootfs tarball to the PVE template cache, skip if already exists.
# Args:
#   $1 - Download URL for the rootfs archive
#   $2 - Destination file path (e.g. /var/lib/vz/template/cache/xxx.tar.xz)
wget_rootfs() {
    local url="$1"
    local dest="$2"

    if [ -f "$dest" ]; then
        echo_info "Template already exists: ${dest}"
    else
        echo_info "Downloading rootfs..."
        echo_debug "URL: ${url}"
        run curl -L --fail --progress-bar -o "$dest" "$url"
        [ -f "$dest" ] || exit_err "Download failed: $url"
        echo_success "Saved: ${dest}"
    fi

    echo_info "Template size: $(du -h "$dest" | awk '{print $1}')"
}

ct_tips(){
    echo_tip "pct start ${CT_ID}"
    echo_tip "pct destroy ${CT_ID} # rm"
    echo_tip "pct console ${CT_ID}"
    echo_tip "pct enter ${CT_ID}   # bypass login"
}

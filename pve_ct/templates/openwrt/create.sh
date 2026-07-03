#!/bin/bash
# Create PVE CT template from OpenWrt container image
# Source: https://images.linuxcontainers.org/images/openwrt/

. ../../../linux/init.sh

echo_script_header

# --- Config ---
OPENWRT_VERSION="25.12"
BASE_URL="https://images.linuxcontainers.org/images/openwrt/${OPENWRT_VERSION}"
ARCH="${ARCH:-amd64}"           # amd64 | arm64
VARIANT="default"

# PVE CT template storage
STORAGE="${STORAGE:-local}"     # PVE storage name (default: local)
TEMPLATE_DIR="/var/lib/vz/template/cache"

# --- Auto-detect latest build date ---
echo_info "Detecting latest build for OpenWrt ${OPENWRT_VERSION} (${ARCH}/${VARIANT})..."

build_list=$(curl -sSL "${BASE_URL}/${ARCH}/${VARIANT}/" \
    | grep -oP '[0-9]{8}_[0-9]{2}:[0-9]{2}/' | sed 's|/||' | sort -r)

if [ -z "$build_list" ]; then
    exit_err "Failed to fetch build list from ${BASE_URL}/${ARCH}/${VARIANT}/"
fi

LATEST_BUILD=$(echo "$build_list" | head -1)
echo_info "Latest build: ${LATEST_BUILD}"

# --- Download rootfs ---
ROOTFS_URL="${BASE_URL}/${ARCH}/${VARIANT}/${LATEST_BUILD}/rootfs.tar.xz"
# PVE template naming: openwrt-25.12-amd64-YYYYMMDD_HHMM.tar.xz
BUILD_TAG=$(echo "$LATEST_BUILD" | tr ':' '_')
TEMPLATE_NAME="openwrt-${OPENWRT_VERSION}-${ARCH}-${BUILD_TAG}.tar.xz"
TEMPLATE_PATH="${TEMPLATE_DIR}/${TEMPLATE_NAME}"

if [ -f "$TEMPLATE_PATH" ]; then
    echo_info "Template already exists: ${TEMPLATE_PATH}"
else
    echo_info "Downloading rootfs..."
    echo_debug "URL: ${ROOTFS_URL}"
    run curl -L --progress-bar -o "$TEMPLATE_PATH" "$ROOTFS_URL"
    [ -f "$TEMPLATE_PATH" ] || exit_err "Download failed: $ROOTFS_URL"
    echo_success "Saved: ${TEMPLATE_PATH}"
fi

echo_info "Template size: $(du -h "$TEMPLATE_PATH" | awk '{print $1}')"

# --- Create CT ---
# Find next available CT ID
existing_ids=$(pct list 2>/dev/null | tail -n +2 | awk '{print $1}' | sort -n)
CT_ID=200
while echo "$existing_ids" | grep -q "^${CT_ID}$"; do
    CT_ID=$((CT_ID + 1))
done

echo_info "Using CT ID: ${CT_ID}"

# Network config (bridged, DHCP)
BRIDGE="${BRIDGE:-vmbr0}"
CT_HOSTNAME="openwrt-${CT_ID}"

echo_title "Creating OpenWrt ${OPENWRT_VERSION} CT ${CT_ID}..."
run pct create $CT_ID ${STORAGE}:vztmpl/${TEMPLATE_NAME} \
    --hostname "$CT_HOSTNAME" \
    --memory 256 \
    --swap 64 \
    --cores 1 \
    --rootfs local-lvm:8 \
    --net0 "name=eth0,bridge=${BRIDGE},ip=dhcp,type=veth,firewall=0" \
    --unprivileged 1 \
    --features nesting=1 \
    --ostype unmanaged \
    --onboot 1 \
    --start 0

[ $? -eq 0 ] && echo_success "CT ${CT_ID} created successfully" || exit_err "CT creation failed"

# --- Show summary ---
echo
echo_info "=== Summary ==="
echo "  CT ID:      ${CT_ID}"
echo "  Hostname:   ${CT_HOSTNAME}"
echo "  Template:   ${TEMPLATE_NAME}"
echo "  Storage:    ${STORAGE}"
echo "  Bridge:     ${BRIDGE}"
echo "  Memory:     256 MB"
echo "  RootFS:     8 GB"
echo
echo_tip "Start the container:  pct start ${CT_ID}"
echo_tip "Open console:         pct console ${CT_ID}"
echo_tip "Enter container:      pct enter ${CT_ID}"
echo_tip "/etc/config/network : wan eth0 dhcp"
echo_tip "run check.sh if cannot access web # web no password"

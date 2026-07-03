#!/bin/bash
# Create PVE CT template from ImmortalWrt container image
# Source: https://downloads.immortalwrt.org/releases/

. ../../../linux/init.sh

echo_script_header

# --- Config ---
RELEASES_URL="https://downloads.immortalwrt.org/releases"
ARCH="${ARCH:-amd64}"           # amd64 | arm64

# Map architecture to ImmortalWrt target subpath and filename arch
case "$ARCH" in
    amd64)  TARGET_SUBPATH="x86/64";      FILENAME_ARCH="x86-64" ;;
    arm64)  TARGET_SUBPATH="armsr/armv8"; FILENAME_ARCH="armsr-armv8" ;;
    *)      exit_err "Unsupported arch: $ARCH (use amd64 or arm64)" ;;
esac

# PVE CT template storage
STORAGE="${STORAGE:-local}"     # PVE storage name (default: local)
TEMPLATE_DIR="/var/lib/vz/template/cache"

# --- Auto-detect latest stable release ---
# Allow override: set OPENWRT_VERSION env var to skip detection
if [ -z "$OPENWRT_VERSION" ]; then
    echo_info "Detecting latest ImmortalWrt release from ${RELEASES_URL}..."

    # Fetch directory listing and extract stable version tags (X.Y.Z format)
    # Excludes rc, SNAPSHOT, faillogs, packages via strict pattern + lookahead
    version_list=$(curl -sSL --fail "${RELEASES_URL}/" \
        | grep -oP 'href="\K[0-9]+\.[0-9]+\.[0-9]+(?=/")' \
        | sort -V -r)

    if [ -z "$version_list" ]; then
        exit_err "Failed to fetch release list from ${RELEASES_URL}/"
    fi

    OPENWRT_VERSION=$(echo "$version_list" | head -1)
fi

echo_info "Release: ImmortalWrt ${OPENWRT_VERSION} (${ARCH})"

# --- Build rootfs URL ---
BASE_URL="${RELEASES_URL}/${OPENWRT_VERSION}/targets/${TARGET_SUBPATH}"
ROOTFS_NAME="immortalwrt-${OPENWRT_VERSION}-${FILENAME_ARCH}-rootfs.tar.gz"
ROOTFS_URL="${BASE_URL}/${ROOTFS_NAME}"

# PVE template naming
TEMPLATE_NAME="immortalwrt-${OPENWRT_VERSION}-${ARCH}.tar.gz"
TEMPLATE_PATH="${TEMPLATE_DIR}/${TEMPLATE_NAME}"

if [ -f "$TEMPLATE_PATH" ]; then
    echo_info "Template already exists: ${TEMPLATE_PATH}"
else
    echo_info "Downloading rootfs..."
    echo_debug "URL: ${ROOTFS_URL}"
    run curl -L --fail --progress-bar -o "$TEMPLATE_PATH" "$ROOTFS_URL"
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
CT_HOSTNAME="immortalwrt-${CT_ID}"

echo_title "Creating ImmortalWrt ${OPENWRT_VERSION} CT ${CT_ID}..."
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
echo_tip "/etc/config/network : br-lan eth0 192.168.1.1"
echo_tip "run check.sh if cannot access web # web no password"

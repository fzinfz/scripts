#!/bin/bash
# Create PVE CT template from OpenWrt container image
# Source: https://images.linuxcontainers.org/images/openwrt/

. $(dirname "${BASH_SOURCE[0]}")/../../../linux/init.sh
. $(dirname "${BASH_SOURCE[0]}")/../../lib.sh

echo_script_header

# --- Config ---
echo_tip "manually change OPENWRT_VERSION in script"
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

wget_rootfs "$ROOTFS_URL" "$TEMPLATE_PATH"

# --- Create CT ---
get_next_ct_id

CT_HOSTNAME="openwrt-${CT_ID}"

create_ct "$CT_ID" "$STORAGE" "$TEMPLATE_NAME" "$CT_HOSTNAME" "$BRIDGE" 

ct_tips
echo_tip "/etc/config/network : wan eth0 dhcp"
echo_tip "run check.sh if cannot access web # web no password"

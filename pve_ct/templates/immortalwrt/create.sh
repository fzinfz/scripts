#!/bin/bash
# Create PVE CT template from ImmortalWrt container image
# Source: https://downloads.immortalwrt.org/releases/

. $(dirname "${BASH_SOURCE[0]}")/../../../linux/init.sh
. $(dirname "${BASH_SOURCE[0]}")/../../lib.sh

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

wget_rootfs "$ROOTFS_URL" "$TEMPLATE_PATH"

# --- Create CT ---
get_next_ct_id

CT_HOSTNAME="immortalwrt-${CT_ID}"

create_ct "$CT_ID" "$STORAGE" "$TEMPLATE_NAME" "$CT_HOSTNAME" "$BRIDGE"

ct_tips
echo_tip "/etc/config/network : br-lan eth0 192.168.1.1"
echo_tip "run check.sh if cannot access web # web no password"

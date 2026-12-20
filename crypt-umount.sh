#!/usr/bin/env bash
set -euo pipefail

MAPPING="encrypted"
MOUNTPOINT="/mnt"

# Unmount
if mountpoint -q "$MOUNTPOINT"; then
    sudo umount "$MOUNTPOINT"
fi

# Lock
if cryptsetup status "$MAPPING" &>/dev/null; then
    sudo cryptsetup close "$MAPPING"
fi

echo "Unmounted and locked"

#!/usr/bin/env bash
set -euo pipefail

DEVICE="/dev/sdb"
MAPPING="encrypted"
MOUNTPOINT="/mnt"

# Unlock
if ! cryptsetup status "$MAPPING" &>/dev/null; then
    sudo cryptsetup open --token-only "$DEVICE" "$MAPPING"
fi

# Mount
if ! mountpoint -q "$MOUNTPOINT"; then
    sudo mount "/dev/mapper/$MAPPING" "$MOUNTPOINT"
fi

echo "Mounted at $MOUNTPOINT"

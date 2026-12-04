#!/bin/bash
set -euo pipefail

: "${VM_ID:?VM_ID must be set}"
CONF_FILE="/etc/pve/lxc/${VM_ID}.conf"

append_if_missing() {
  local line="$1"
  if ! grep -Fxq "$line" "$CONF_FILE"; then
    echo "$line" >> "$CONF_FILE"
  fi
}

echo "Updating LXC config ${CONF_FILE}..."

append_if_missing "lxc.apparmor.profile: unconfined"
append_if_missing "lxc.cap.drop:"
append_if_missing "lxc.cgroup2.devices.allow: c 10:200 rwm"
append_if_missing "lxc.mount.auto: proc:rw sys:rw"
append_if_missing "lxc.mount.entry: /dev/net dev/net none bind,create=dir"

pct reboot "${VM_ID}"

echo "Waiting for LXC ${VM_ID} to come back online..."
for _ in $(seq 1 30); do
  if pct status "${VM_ID}" | grep -q "running"; then
    sleep 5
    exit 0
  fi
  sleep 2
done

echo "Timed out waiting for LXC ${VM_ID} to start" >&2
exit 1

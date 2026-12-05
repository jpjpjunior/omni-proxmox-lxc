#!/bin/bash
set -euo pipefail

: "${VM_ID:?VM_ID must be set}"
CONF_FILE="/etc/pve/lxc/${VM_ID}.conf"

append_if_missing() {
  local line="$1"
  if ! grep -Fxq "$line" "$CONF_FILE"; then
    echo "$line" >> "$CONF_FILE"
    CHANGED=1
  fi
}

echo "Updating LXC config ${CONF_FILE}..."

CHANGED=0
# Nesting cannot be set through the API with a token (feature flags on
# privileged containers are root@pam-only), so it is added here and
# activated by the reboot below.
append_if_missing "features: nesting=1"
append_if_missing "lxc.apparmor.profile: unconfined"
append_if_missing "lxc.cap.drop:"
append_if_missing "lxc.cgroup2.devices.allow: c 10:200 rwm"
append_if_missing "lxc.mount.auto: proc:rw sys:rw"
append_if_missing "lxc.mount.entry: /dev/net dev/net none bind,create=dir"

if [ "$CHANGED" -eq 0 ]; then
  echo "LXC config already up to date, no reboot needed."
  exit 0
fi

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

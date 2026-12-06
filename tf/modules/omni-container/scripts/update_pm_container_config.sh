#!/bin/bash
set -euo pipefail
# Self-cleanup: Terraform's remote-exec runs each inline element in a
# separate SSH session, so a trap set from the provisioner would not
# survive. Deleting the script on exit from inside guarantees cleanup
# even when the run itself fails.
trap 'rm -f -- "$0"' EXIT

: "${VM_ID:?VM_ID must be set}"
: "${UNPRIVILEGED:?UNPRIVILEGED must be set to true or false}"
CONF_FILE="/etc/pve/lxc/${VM_ID}.conf"

append_if_missing() {
  local line="$1"
  if ! grep -Fxq "$line" "$CONF_FILE"; then
    echo "$line" >> "$CONF_FILE"
    CHANGED=1
  fi
}

# Nesting cannot be set through the API with a token (feature flags on
# privileged containers are root@pam-only), so it is added here and
# activated by the reboot below. Add nesting=1 to the features: key
# without duplicating an existing entry or leaving an empty value behind.
ensure_nesting() {
  if ! grep -Eq '^features:' "$CONF_FILE"; then
    echo "features: nesting=1" >> "$CONF_FILE"
    CHANGED=1
  elif ! grep -Eq '^features:[[:space:]]*(.*,)?nesting=1(,.*)?$' "$CONF_FILE"; then
    if grep -Eq '^features:[[:space:]]*$' "$CONF_FILE"; then
      sed -i 's/^features:[[:space:]]*$/features: nesting=1/' "$CONF_FILE"
    else
      sed -i '/^features:/s/$/,nesting=1/' "$CONF_FILE"
    fi
    CHANGED=1
  fi
}

echo "Updating LXC config ${CONF_FILE} (unprivileged=${UNPRIVILEGED})..."

CHANGED=0
ensure_nesting

if [ "$UNPRIVILEGED" = "true" ]; then
  # Unprivileged containers must not use cgroup2 device allows or
  # privileged mount overrides. The LXC-native dev0 passthrough maps
  # /dev/net/tun (10:200) into the container's user namespace with
  # 0666 so the Omni WireGuard interface can be created.
  append_if_missing "dev0: /dev/net/tun,uid=0,gid=0,mode=0666"
else
  # Privileged containers: unconfined AppArmor, full capabilities and
  # rw proc/sys mounts are required by the Omni WireGuard setup, and
  # the tun device is bind-mounted explicitly (only /dev/net/tun, not
  # all of /dev/net) with the matching cgroup device allow.
  append_if_missing "lxc.apparmor.profile: unconfined"
  append_if_missing "lxc.cap.drop:"
  append_if_missing "lxc.cgroup2.devices.allow: c 10:200 rwm"
  append_if_missing "lxc.mount.auto: proc:rw sys:rw"
  append_if_missing "lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file"
fi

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

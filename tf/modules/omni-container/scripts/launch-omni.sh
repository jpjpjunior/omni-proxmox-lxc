#!/bin/bash
set -euo pipefail

ENV_FILE="/etc/omni/omni.env"
OMNI_BIN="/usr/local/bin/omni"
OMNICTL_BIN="/usr/local/bin/omnictl"
CERT_DIR="/etc/omni/certs"
OMNI_ASC="/var/lib/omni/omni.asc"
SERVICE_FILE="/etc/systemd/system/omni.service"

# shellcheck disable=SC1090
source "$ENV_FILE"

if [ ! -f "${CERT_DIR}/chain.crt" ] || [ ! -f "${CERT_DIR}/tls.key" ]; then
  echo "Missing ${CERT_DIR}/chain.crt or ${CERT_DIR}/tls.key" >&2
  exit 1
fi

# Enforce strict key/cert permissions before anything reads them.
chmod 700 "$CERT_DIR"
chmod 644 "${CERT_DIR}/chain.crt"
chmod 600 "${CERT_DIR}/tls.key"

if [ ! -c /dev/net/tun ]; then
  echo "/dev/net/tun is missing inside LXC container" >&2
  exit 1
fi

# Omni fetches the OIDC discovery document at startup (go-oidc
# NewProvider fetches <provider-url>/.well-known/openid-configuration and
# aborts with the raw HTTP error if it does not answer 200). Check it here
# so a wrong omni_config.oidc_provider_url fails fast with a clear message
# instead of a cryptic "404 Not Found: {...}" from the omni service.
if [ "$OMNI_AUTH_TYPE" = "oidc" ]; then
  DISCOVERY_URL="${OMNI_OIDC_PROVIDER_URL%/}/.well-known/openid-configuration"
  if ! curl -fsSL --connect-timeout 10 --max-time 20 "$DISCOVERY_URL" -o /dev/null; then
    echo "ERROR: the OIDC provider discovery document is not reachable:" >&2
    echo "  $DISCOVERY_URL" >&2
    echo "omni_config.oidc_provider_url must be the provider's issuer URL WITHOUT" >&2
    echo "/.well-known/openid-configuration appended, e.g.:" >&2
    echo "  Authentik: https://id.example.com/application/o/<application-slug>/" >&2
    echo "  Keycloak:  https://id.example.com/realms/<realm>" >&2
    echo "  Pocket ID / Authelia: https://id.example.com" >&2
    exit 1
  fi
fi

BASE_URL="https://github.com/siderolabs/omni/releases/download/v${OMNI_VERSION}"

# Skip the download (and the downtime of restarting with a new binary) when the
# requested version is already installed.
INSTALLED_VERSION=""
[ -f /var/lib/omni/.omni-version ] && INSTALLED_VERSION="$(cat /var/lib/omni/.omni-version)"

# Verify a downloaded asset against the release sha256sum.txt. The awk
# match also tolerates path-prefixed entries ("dist/omni-linux-amd64").
verify_sha256() {
  local checksums_file="$1"
  local asset_name="$2"
  local local_file="$3"
  local expected
  expected="$(awk -v f="$asset_name" '$2 == f || $2 ~ ("/" f "$") { print $1; exit }' "$checksums_file")"
  if [ -z "$expected" ]; then
    echo "ERROR: no SHA-256 entry found for ${asset_name} in sha256sum.txt" >&2
    return 1
  fi
  printf '%s  %s\n' "$expected" "$local_file" | sha256sum -c - >/dev/null
}

if [ "$INSTALLED_VERSION" != "${OMNI_VERSION}" ]; then
  if systemctl is-active --quiet omni; then
    systemctl stop omni
  fi

  TMP_DIR="$(mktemp -d)"
  trap 'rm -rf "$TMP_DIR"' EXIT

  echo "Downloading Omni v${OMNI_VERSION} checksums..."
  curl -fsSL --connect-timeout 10 --max-time 30 "${BASE_URL}/sha256sum.txt" -o "${TMP_DIR}/sha256sum.txt"

  OMNI_ASSET="omni-${OMNI_TARGET_PLATFORM}-${OMNI_ARCH}"
  echo "Downloading ${OMNI_ASSET} v${OMNI_VERSION}..."
  curl -fsSL "${BASE_URL}/${OMNI_ASSET}" -o "${TMP_DIR}/${OMNI_ASSET}"
  verify_sha256 "${TMP_DIR}/sha256sum.txt" "$OMNI_ASSET" "${TMP_DIR}/${OMNI_ASSET}" || exit 1
  install -m 755 "${TMP_DIR}/${OMNI_ASSET}" "$OMNI_BIN"

  # Omni serves the omnictl download modal from ./omnictl/ relative to the
  # service WorkingDirectory (/var/lib/omni) and refuses to start when the
  # directory does not exist. Download the release binaries for all UI
  # variants, verified against the same checksums file; each download is
  # best-effort so a flaky mirror or a new platform asset can never block
  # the launch.
  mkdir -p /var/lib/omni/omnictl
  HOST_OMNICTL_ASSET="omnictl-${OMNI_TARGET_PLATFORM}-${OMNI_ARCH}"

  for variant in omnictl-darwin-amd64 omnictl-darwin-arm64 omnictl-linux-amd64 omnictl-linux-arm64 omnictl-windows-amd64.exe; do
    echo "Downloading ${variant} v${OMNI_VERSION}..."
    if curl -fsSL "${BASE_URL}/${variant}" -o "${TMP_DIR}/${variant}" \
      && verify_sha256 "${TMP_DIR}/sha256sum.txt" "$variant" "${TMP_DIR}/${variant}"; then
      install -m 755 "${TMP_DIR}/${variant}" "/var/lib/omni/omnictl/${variant}"
    else
      echo "WARNING: failed to download or verify ${variant}; UI download for this variant will be unavailable" >&2
    fi
  done

  # Reuse the verified host variant as the omnictl CLI instead of
  # downloading it a second time. The host variant must exist and verify.
  if [ ! -x "/var/lib/omni/omnictl/${HOST_OMNICTL_ASSET}" ]; then
    echo "ERROR: required host CLI binary ${HOST_OMNICTL_ASSET} failed to download or verify" >&2
    exit 1
  fi
  install -m 755 "/var/lib/omni/omnictl/${HOST_OMNICTL_ASSET}" "$OMNICTL_BIN"

  mkdir -p /var/lib/omni
  # Written last: a failure anywhere above leaves the old stamp behind so
  # the next run retries the download.
  echo "${OMNI_VERSION}" > /var/lib/omni/.omni-version

else
  echo "Omni v${OMNI_VERSION} already installed, skipping download."
fi

# The omnictl download directory must exist even when the binary version is
# unchanged (it may have been wiped with the state directory).
mkdir -p /var/lib/omni/omnictl

AUTH_ARGS=""
if [ "$OMNI_AUTH_TYPE" = "auth0" ]; then
  AUTH_ARGS="--auth-auth0-enabled=true \\
  --auth-auth0-domain=${OMNI_AUTH0_DOMAIN} \\
  --auth-auth0-client-id=${OMNI_AUTH0_CLIENT_ID}"
else
  AUTH_ARGS="--auth-auth0-enabled=false \\
  --auth-oidc-enabled=true \\
  --auth-oidc-provider-url=${OMNI_OIDC_PROVIDER_URL} \\
  --auth-oidc-client-id=${OMNI_OIDC_CLIENT_ID} \\
  --auth-oidc-scopes=openid \\
  --auth-oidc-scopes=profile \\
  --auth-oidc-scopes=email"
fi

cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Sidero Labs Omni
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=300
StartLimitBurst=5

[Service]
Type=simple
User=root
WorkingDirectory=/var/lib/omni
# launch.env is bash-quoted and only sourced by this script. The OIDC
# client secret lives in a separate systemd-only file: systemd < v256
# (Proxmox VE 8 ships 252) does not parse single quotes in
# EnvironmentFile, so bash single-quoting there would deliver the quotes
# into the secret. secret.env is written with systemd double-quote
# escaping instead, and the leading "-" keeps Auth0 deployments
# (no client secret) working.
EnvironmentFile=${ENV_FILE}
EnvironmentFile=-/etc/omni/secret.env
UMask=0077
LimitNOFILE=65536
ExecStart=${OMNI_BIN} \\
  --account-id=${OMNI_ACCOUNT_ID} \\
  --name=${OMNI_NAME} \\
  --cert=${CERT_DIR}/chain.crt \\
  --key=${CERT_DIR}/tls.key \\
  --machine-api-cert=${CERT_DIR}/chain.crt \\
  --machine-api-key=${CERT_DIR}/tls.key \\
  --private-key-source=file://${OMNI_ASC} \\
  --etcd-embedded-db-path=/var/lib/omni/etcd/ \\
  --sqlite-storage-path=/var/lib/omni/sqlite/omni.db \\
  --event-sink-port=8091 \\
  --bind-addr=0.0.0.0:443 \\
  --machine-api-bind-addr=0.0.0.0:8090 \\
  --k8s-proxy-bind-addr=0.0.0.0:8100 \\
  --advertised-api-url=${OMNI_API_URL} \\
  --machine-api-advertised-url=${OMNI_API_URL}:8090 \\
  --siderolink-wireguard-advertised-addr=${OMNI_WG_ADDR}:50180 \\
  --advertised-kubernetes-proxy-url=${OMNI_API_URL}:8100/ \\
  --initial-users=${OMNI_INITIAL_USERS} \\
  "--eula-accept-name=${OMNI_EULA_NAME}" \\
  --eula-accept-email=${OMNI_EULA_EMAIL} \\
  ${AUTH_ARGS}
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable omni
systemctl restart omni

sleep 5
if ! systemctl is-active --quiet omni; then
  echo "Omni service failed to start. Recent logs:" >&2
  journalctl -u omni -n 50 --no-pager >&2
  exit 1
fi

echo "Omni v${OMNI_VERSION} is running."

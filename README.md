# Sidero Labs Omni deployment on a Proxmox LXC container with Terraform/OpenTofu

This project automates the deployment of Sidero Labs [Omni](https://omni.siderolabs.com/) on a Proxmox LXC container using Terraform/OpenTofu. One apply creates and configures an LXC container running Ubuntu 24.04, verifies and installs the Omni binaries against the release checksums, installs Omni as a systemd service, and installs an nftables firewall inside the container. All provisioning happens through a non-root-friendly workflow: the Proxmox API token does the container work, and a small set of host-side changes are applied over root SSH.

## Prerequisites

- Before you start, please watch [How to install Omni on-prem](https://www.youtube.com/watch?v=wd3lI3qf-3w) to get an understanding of how Omni is installed on-prem
- Terraform 1.5.0+ / OpenTofu 1.6.0+
- Proxmox VE 8.x with API access; basic Proxmox knowledge is required
- SSH access to the Proxmox server as root — either the root password or an SSH agent loaded with a key authorized for root (`proxmox.ssh_use_agent = true`)
- A valid domain name for `omni_config.api_url` and valid TLS certificates (`chain.crt` and `tls.key`, placed as described below)
- An OIDC provider (recommended) or an Auth0 application (see the video above)

## What gets deployed

| Component | Details |
| --- | --- |
| LXC container | Ubuntu 24.04 (cloud image, SHA-256 pinned), VM id `container.vm_id`, 2 vCPU / 4 GB / 20 GB by default |
| Omni | Stock `omni` binary from the [Sidero releases](https://github.com/siderolabs/omni/releases) as a systemd service, version pinned by `omni_config.version` |
| omnictl | Installed to `/usr/local/bin/omnictl`, plus all UI download variants served at `/api/omnictl/` |
| etcd encryption key | GPG-generated `omni.asc` (idempotent — an existing key is kept) |
| Firewall | nftables table `omni_fw` inside the container (see [Container firewall](#container-firewall)) |

Omni listens on these ports inside the container:

| Port | Protocol | Purpose |
| --- | --- | --- |
| 22 | TCP | SSH (provisioning and administration) |
| 443 | TCP | Omni UI, API and gRPC |
| 8090 | TCP | Omni machine API |
| 8091 | TCP | Talos event sink |
| 8100 | TCP | Omni Kubernetes proxy |
| 50180 | UDP | SideroLink WireGuard (Talos machines) |

## Usage

1. Copy the example and fill in your environment:
   ```bash
   cd tf
   cp terraform.tfvars.example terraform.tfvars
   ```
2. Place your certificates in the `tf/modules/omni-container/certs` directory as `chain.crt` and `tls.key`
3. Initialize:
   ```bash
   tofu init   # or: terraform init
   ```
4. Review and apply:
   ```bash
   tofu plan
   tofu apply
   ```
5. Point the domain used in `omni_config.api_url` at the container IP (DNS record, or a hosts file entry for testing):
   ```bash
   # /etc/hosts
   1.2.3.4 omni.example.com
   ```
6. Open `https://omni.example.com`, sign in through your OIDC provider and accept the EULA with the configured name/email.
7. The generated SSH key, container password and Omni account ID are available as outputs:
   ```bash
   tofu output omni_url
   tofu output omni_account_id
   tofu output ubuntu_container_private_key   # sensitive
   tofu output ubuntu_container_password      # sensitive
   ```

## Configuration

All settings live in three objects in `terraform.tfvars` (see [`tf/terraform.tfvars.example`](tf/terraform.tfvars.example)). Every field has a default unless marked required.

### `proxmox` — connection and authentication

| Field | Required | Default | Description |
| --- | --- | --- | --- |
| `ip` | yes | — | Proxmox host address |
| `api_token` | yes | — | API token in `user@realm!name=uuid` form |
| `root_password` | unless `ssh_use_agent` | `""` | Root password for the host-side SSH steps |
| `node_name` | no | `"pve"` | Proxmox node name |
| `ssh_username` | no | `"root"` | Must stay `root` (the host-side script edits `/etc/pve/lxc/<id>.conf`) |
| `ssh_use_agent` | no | `false` | Use your local SSH agent instead of the root password |
| `insecure` | no | `true` | Accept the Proxmox self-signed certificate |
| `template_datastore_id` | no | `"local"` | Where the Ubuntu template is stored |

### `container` — LXC container specifications

| Field | Required | Default | Description |
| --- | --- | --- | --- |
| `disk_datastore_id`, `ipv4_cidr`, `ipv4_gateway` | yes | — | Disk storage, static IP/CIDR and gateway |
| `vm_id` | no | `200` | Proxmox VM/CT id |
| `hostname` | no | `"omni"` | Container hostname |
| `cpu_cores`, `memory_mb`, `swap_mb`, `disk_size_gb` | no | 2 / 4096 / 512 / 20 | Resources |
| `network_bridge` | no | `"vmbr0"` | Bridge for `eth0` |
| `network_firewall` | no | `false` | Proxmox-level firewall on the vNIC (complements the in-container firewall below) |
| `firewall_enabled` | no | `true` | Install the in-container nftables firewall |
| `firewall_trusted_cidrs` | no | all RFC1918 ranges | IPv4 CIDRs allowed to reach SSH + Omni ports — **narrow this to your lab subnet** |
| `unprivileged` | no | `false` | **Experimental**, force-new; see [Unprivileged mode](#unprivileged-mode-experimental) |
| `dns_servers` | no | `null` | Leave unset to inherit the Proxmox host's resolvers |
| `existing_template_file_id` | no | `""` | Skip the template download if a suitable template already exists on the node |
| `template_download_url` | no | pinned dated Ubuntu 24.04 build | Template source |
| `template_checksum`, `template_checksum_algorithm` | no | pinned SHA-256 | Verified against the download; required if you override the URL |

### `omni_config` — the Omni instance

| Field | Required | Default | Description |
| --- | --- | --- | --- |
| `api_url` | yes | — | Public Omni URL, e.g. `https://omni.example.com` |
| `initial_users` | yes | — | Initial user email(s) |
| `eula_accept_name`, `eula_accept_email` | yes | — | EULA acceptance |
| `version` | no | `"1.14.1"` | Omni release; bumps re-download and restart the service |
| `name`, `target_platform`, `arch` | no | `"onprem-omni"` / `linux` / `amd64` | Instance name and binary platform |
| `auth_type` | no | `"oidc"` | `"oidc"` or `"auth0"` |
| `oidc_provider_url`, `oidc_client_id`, `oidc_client_secret` | for OIDC | `""` | Issuer URL (see below) and OIDC client credentials |
| `auth0_domain`, `auth0_client_id` | for Auth0 | `""` | Auth0 tenant and client id |

## Authentication

### OIDC (recommended)

`omni_config.oidc_provider_url` must be the provider's **issuer URL** — not the discovery URL. Omni fetches `<issuer>/.well-known/openid-configuration` at startup; the launch script runs the same fetch as a preflight and fails fast with the tested URL if it does not answer 200:

- **Authentik:** `https://id.example.com/application/o/<application-slug>/`
- **Keycloak:** `https://id.example.com/realms/<realm>`
- **Pocket ID / Authelia:** `https://id.example.com`

You can verify an issuer before deploying:

```bash
curl -i "https://<your-provider-url>/.well-known/openid-configuration"
```

It must return `200` with a JSON document containing `issuer` and `authorization_endpoint`.

### Client secret handling

The OIDC client secret is **not** stored in the bash-quoted `omni.env`. systemd before v256 (Proxmox VE 8 ships 252) does not parse single quotes in `EnvironmentFile` values, so bash single-quoting there would deliver the quotes into the secret. Instead it is written to a systemd-only `/etc/omni/secret.env` (mode 600) with systemd double-quote escaping, and loaded via `EnvironmentFile=-/etc/omni/secret.env` — the leading `-` keeps Auth0 deployments (no client secret) working. A changed secret re-runs the launch step and restarts Omni.

## Container firewall

When `container.firewall_enabled = true` (the default), the module installs an **nftables firewall inside the container** (`configure-firewall.sh`, managed as `terraform_data.configure_omni_firewall`) before Omni is launched: the `inet omni_fw` table applies an input policy of **drop**, with loopback, established connections, ICMP and IPv6 neighbor discovery always allowed, and everything else restricted to `firewall_trusted_cidrs`. Forward is dropped; egress stays open (Omni needs HTTPS to GitHub and `factory.talos.dev`, plus DNS and NTP).

The ruleset is written to `/etc/nftables.conf`, applied as a single nft transaction (so an established provisioning SSH session cannot be cut mid-apply), and enabled via `nftables.service` so it survives container reboots. Set `firewall_enabled = false` to remove the table again.

This complements the Proxmox-level firewall: `network_firewall` controls Proxmox's own firewall zone on the vNIC, while this layer filters inside the container itself.

## Upgrading Omni

Bump `omni_config.version` and apply. The launch script only re-downloads when the version actually changes; every downloaded binary (omni and all five omnictl variants) is verified against the release `sha256sum.txt` before installation, and a corrupted or missing download aborts before anything is installed. `/usr/local/bin/omnictl` is installed from the verified host variant instead of a second download. The etcd encryption key and all state under `/var/lib/omni` are kept across upgrades.

## Unprivileged mode (experimental)

By default the container runs privileged with an unconfined AppArmor profile because Omni needs `/dev/net/tun` for WireGuard. Setting `container.unprivileged = true` instead:

- runs the container unprivileged (better isolation, and feature-flag changes are no longer root-only through the API)
- passes through **only** `/dev/net/tun` via LXC's `dev0` device entry
- drops the unconfined AppArmor profile, the empty `cap.drop` and the `proc:rw sys:rw` mount overrides

This path has only been validated on a scratch container — test it (check `ls -l /dev/net/tun` inside the container and that Omni brings up its WireGuard interface without errors) before promoting it to your main deployment. Flipping the value is a **force-new** change: the container is destroyed and recreated, so back up `/var/lib/omni` first.

## Outputs

| Output | Description |
| --- | --- |
| `omni_url` | The deployed Omni URL |
| `container_ip` | Container IPv4 address |
| `omni_account_id` | Generated Omni account id |
| `ubuntu_container_public_key` / `ubuntu_container_private_key` | Generated container SSH key pair (private key sensitive) |
| `ubuntu_container_password` | Generated container root password (sensitive) |

## Migrating from v0.0.1-rc4 and earlier

Earlier releases used different resource names, VM id 100, `/root` paths and the 24.10 template. Applying the current code against an old state **will replace the container and erase Omni's data** (machines, users, etcd database, `omni.asc` key). To migrate:

1. Back up the Omni state. The safest option is to stop Omni and copy the whole `/var/lib/omni` directory off the container. For future rebuilds, consider moving `/var/lib/omni` onto a bind-mounted Proxmox `mount_point` so the data survives container replacement.
2. Remove the resources that were replaced by other constructs:
   ```bash
   tofu state rm 'module.omni-container.null_resource.create_cert_dir'
   tofu state rm 'module.omni-container.null_resource.upload_certs'
   tofu state rm 'module.omni-container.null_resource.etcd_encryption_key_generate'
   tofu state rm 'module.omni-container.null_resource.update_proxmox_container_config'
   tofu state rm 'module.omni-container.null_resource.launch_omni'
   tofu state rm 'module.omni-container.proxmox_virtual_environment_download_file.ubuntu_24_10_lxc_img'
   ```
3. Reformat `terraform.tfvars` to the new object structure (the old flat variables no longer exist).
4. If you want to keep the existing container, set `container.vm_id = 100` and `container.existing_template_file_id` to the id of the template already on the node so Terraform does not need to replace it. Otherwise accept the replacement and restore the Omni data from your backup after the apply.
5. Run `tofu plan` and read it carefully before applying.

## Troubleshooting

### `failed to create mux: failed to read directory "./omnictl/": no such file or directory`

Omni serves the omnictl download files from `./omnictl/` relative to the systemd `WorkingDirectory` (`/var/lib/omni`) and refuses to start if the directory is missing. The current `launch-omni.sh` creates it and downloads the release binaries for all UI variants (best-effort).

### `HTTP 403 ... Permission check failed (changing feature flags for privileged container is only allowed for root@pam)`

Proxmox does not let API tokens change the `features` block of a privileged container — only a real `root@pam` login can. The module handles this by applying `features: nesting=1` in the host-side script (`update_pm_container_config.sh`) instead of through the API. If a plan still diffs on `features`, apply the change once as root on the host (`pct set <vmid> --features nesting=1`) or move to `container.unprivileged = true`, where the restriction does not apply.

### `WARN: Systemd 255 detected. You may need to enable nesting.`

Informational provider warning on container create/start. `features: nesting=1` is applied by the host-side script; the warning is safe to ignore.

### Omni fails at startup with a raw HTTP error mentioning OIDC

The discovery document at `omni_config.oidc_provider_url` was not reachable or did not return 200 — the launch script runs this exact check as a preflight and prints the tested URL plus per-provider issuer examples. See [Authentication](#authentication); the most common cause is pasting the discovery URL instead of the issuer URL.

### Template download fails with 403 from `cloud-images.ubuntu.com`

Set `container.existing_template_file_id` to a template already present on the node (upload it manually once), and Terraform will skip the download step.

### OIDC login rejected / "invalid client"

If `omni_config.oidc_client_secret` is set, it is delivered to Omni through `/etc/omni/secret.env` (see [Client secret handling](#client-secret-handling)). Verify inside the container that the file exists, is mode 600, contains one `OMNI_AUTH_OIDC_CLIENT_SECRET="..."` line with the secret's real characters, and that the omni unit includes `EnvironmentFile=-/etc/omni/secret.env` (`systemctl cat omni`).

## Security Considerations

- This project is designed for Proxmox and HomeLabs. It has not been designed for production systems at this time
- It is tested in an isolated, secured network behind strict firewall rules
- For simplicity, the project generates passwords and SSH keys that are stored in plain text in Terraform's state — protect your state file (restrict permissions, never commit it, and consider OpenTofu's native state encryption)
- All downloaded binaries (omni, omnictl, every UI variant) are verified against the release `sha256sum.txt` before installation
- Certificates and the OIDC client secret get strict file permissions (cert dir 700, `tls.key` 600, `secret.env` 600), and the omni unit sets `UMask=0077` and `LimitNOFILE=65536`
- The container runs privileged with an unconfined AppArmor profile because Omni needs `/dev/net/tun` for WireGuard — run it only on a trusted host, keep the in-container firewall enabled, and narrow `firewall_trusted_cidrs` to your actual lab subnet; see [Unprivileged mode](#unprivileged-mode-experimental) for the experimental hardened path

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## License

[MIT License](LICENSE)

# Sidero Labs Omni deployment on a Proxmox LXC container with Terraform/OpenTofu

This project automates the deployment of Sidero Labs [Omni](https://omni.siderolabs.com/) on a Proxmox LXC container using Terraform/OpenTofu. It creates and configures an LXC container running Ubuntu 24.04, uploads your certificates, generates the etcd encryption key, and installs Omni as a systemd service.

## Prerequisites

- Before you start, please watch [How to install Omni on-prem](https://www.youtube.com/watch?v=wd3lI3qf-3w) to get an understanding of how Omni is installed on-prem
- Terraform (1.5.0 or later) / OpenTofu (1.6.0 or later)
- Proxmox server already installed with API access. Basic Proxmox knowledge is required
- SSH access to the Proxmox server, either the root password or an SSH agent loaded with a key authorized for root
- A valid domain name and valid TLS certificates (place `chain.crt` and `tls.key` as described below)
- An OIDC provider (recommended) or an Auth0 app pre-configured (see the video above)

## Configuration

All settings live in three objects, set in `terraform.tfvars` (see
[`tf/terraform.tfvars.example`](tf/terraform.tfvars.example)):

- `proxmox`: connection and authentication for the Proxmox node
  - `ip`, `node_name`, `api_token` (required)
  - `root_password` — required unless `ssh_use_agent = true`
  - `insecure`, `ssh_username`, `ssh_use_agent`, `template_datastore_id` (optional)
- `container`: LXC container specifications and networking
  - `disk_datastore_id`, `ipv4_cidr`, `ipv4_gateway` (required)
  - `vm_id`, `hostname`, `cpu_cores`, `memory_mb`, `swap_mb`, `disk_size_gb`, `network_bridge`, `network_firewall` (optional)
  - `dns_servers` (optional) — leave unset to inherit the Proxmox host's resolvers
  - `existing_template_file_id` (optional) — skip the template download if you already have one
  - `template_download_url`, `template_checksum`, `template_checksum_algorithm` (optional) — the default pins a dated Ubuntu 24.04 build; if you override the URL, set a matching checksum
- `omni_config`: configuration for the Omni instance
  - `api_url`, `initial_users`, `eula_accept_name`, `eula_accept_email` (required)
  - `version`, `target_platform`, `arch`, `name` (optional)
  - `auth_type` = `"oidc"` (default) with `oidc_provider_url`, `oidc_client_id`, `oidc_client_secret`
  - or `auth_type` = `"auth0"` with `auth0_domain`, `auth0_client_id`

## Usage

1. Copy the example and fill in your environment:
   ```bash
   cd tf
   cp terraform.tfvars.example terraform.tfvars
   ```
2. Place your certificates in the `tf/modules/omni-container/certs` directory as `chain.crt` and `tls.key`
3. Initialize:
   ```bash
   terraform init   # or: tofu init
   ```
4. Review and apply:
   ```bash
   terraform plan
   terraform apply  # or: tofu apply
   ```
5. To access the Omni UI, point the domain used in `omni_config.api_url` at the container IP in your local hosts file, for example:
   ```bash
   # /etc/hosts
   1.2.3.4 omni.example.com
   ```
6. The generated SSH key, password and Omni account ID are available as outputs (`terraform output ubuntu_container_private_key`, etc.)

## Features

- Creates a privileged LXC container running Ubuntu 24.04 with nesting enabled
- Configures network settings with a static IP
- Sets up SSH access with generated keys
- Verifies the template download against a pinned SHA-256 checksum
- Generates the etcd encryption key (idempotent — existing keys are kept)
- Uploads certificates and deploys Omni as a systemd service
- Adds the LXC config entries needed for `/dev/net/tun` (WireGuard) and reboots the container only when something changed
- Supports OIDC and Auth0 authentication; the OIDC client secret is passed through the `OMNI_AUTH_OIDC_CLIENT_SECRET` environment variable as recommended by Omni 1.14.x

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

## Maintenance

To update the container configuration or redeploy:

1. Make the necessary changes to `terraform.tfvars` (for example bump `omni_config.version`)
2. Run `terraform plan` to review changes
3. Apply changes with `terraform apply`

Version upgrades and configuration changes rerun `launch-omni.sh`; the binary is only re-downloaded when the version actually changes, and the etcd encryption key is reused.

## Security Considerations

- This project is designed for Proxmox and HomeLabs. It has not been designed for production systems at this time
- It is tested in an isolated, secured network behind strict firewall rules
- For simplicity, the project generates passwords and SSH keys that are stored in plain text in Terraform's state
- The container runs privileged with an unconfined AppArmor profile because Omni needs `/dev/net/tun` for WireGuard — run it only on a trusted host

## Contributing

Contributions are welcome! Please feel free to submit a Pull Request.

## License

[MIT License](LICENSE)

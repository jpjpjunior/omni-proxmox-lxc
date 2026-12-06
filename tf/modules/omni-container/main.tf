locals {
  certs_path = "${path.module}/certs"
  cert_files = toset([
    for f in fileset(local.certs_path, "*") : f
    if !contains([".gitkeep", "README.md"], f)
  ])
  generate_etcd_gpg_path = "${path.module}/scripts/generate-etcd-gpg.sh"
  update_pm_script_path  = "${path.module}/scripts/update_pm_container_config.sh"
  launch_omni_script     = "${path.module}/scripts/launch-omni.sh"
  firewall_script        = "${path.module}/scripts/configure-firewall.sh"

  container_ip = split("/", var.container.ipv4_cidr)[0]
  api_url      = trimsuffix(var.omni_config.api_url, "/")

  template_file_id = (
    var.container.existing_template_file_id != ""
    ? var.container.existing_template_file_id
    : proxmox_download_file.ubuntu_lxc_img[0].id
  )

  # Every value is written single-quoted with '\'' escaping so the file is safe
  # to `source` in launch-omni.sh and is parsed correctly by systemd's
  # EnvironmentFile (quotes are stripped by both).
  omni_env_content = join("\n", compact(flatten([
    for k, v in {
      OMNI_VERSION                 = var.omni_config.version
      OMNI_TARGET_PLATFORM         = var.omni_config.target_platform
      OMNI_ARCH                    = var.omni_config.arch
      OMNI_ACCOUNT_ID              = random_uuid.omni_account_id.result
      OMNI_NAME                    = var.omni_config.name
      OMNI_API_URL                 = local.api_url
      OMNI_WG_ADDR                 = local.container_ip
      OMNI_INITIAL_USERS           = var.omni_config.initial_users
      OMNI_EULA_NAME               = var.omni_config.eula_accept_name
      OMNI_EULA_EMAIL              = var.omni_config.eula_accept_email
      OMNI_AUTH_TYPE               = var.omni_config.auth_type
      OMNI_AUTH0_DOMAIN            = var.omni_config.auth0_domain
      OMNI_AUTH0_CLIENT_ID         = var.omni_config.auth0_client_id
      OMNI_OIDC_PROVIDER_URL       = var.omni_config.oidc_provider_url
      OMNI_OIDC_CLIENT_ID          = var.omni_config.oidc_client_id
    } : v != "" ? ["${k}='${replace(v, "'", "'\\''")}'"] : []
  ])))

  # The OIDC client secret must NOT live in omni.env: systemd < v256
  # (Proxmox VE 8 ships 252) does not parse single quotes in
  # EnvironmentFile, so the bash single-quoting above would deliver the
  # quotes into the secret. It is written to a systemd-only file with
  # systemd double-quote escaping (backslashes first, then quotes —
  # reversing the order would corrupt the value), and consumed via
  # EnvironmentFile=-/etc/omni/secret.env in the omni unit.
  omni_secret_env_content = (
    var.omni_config.oidc_client_secret != ""
    ? "OMNI_AUTH_OIDC_CLIENT_SECRET=\"${replace(replace(var.omni_config.oidc_client_secret, "\\", "\\\\"), "\"", "\\\"")}\"\n"
    : ""
  )
}

resource "random_uuid" "omni_account_id" {}

resource "random_password" "ubuntu_container_password" {
  length           = 20
  override_special = "_%@"
  special          = true
}

resource "tls_private_key" "ubuntu_container_key" {
  algorithm = "RSA"
  rsa_bits  = 4096
}

resource "proxmox_download_file" "ubuntu_lxc_img" {
  count = var.container.existing_template_file_id == "" ? 1 : 0

  content_type       = "vztmpl"
  datastore_id       = var.proxmox.template_datastore_id
  node_name          = var.proxmox.node_name
  url                = var.container.template_download_url
  checksum           = var.container.template_checksum
  checksum_algorithm = var.container.template_checksum_algorithm
}

resource "proxmox_virtual_environment_container" "omni_container" {
  node_name    = var.proxmox.node_name
  vm_id        = var.container.vm_id
  unprivileged = var.container.unprivileged
  lifecycle {
    ignore_changes = [features]
  }
  # NOTE: no "features" block here on purpose. Proxmox only lets the real
  # root@pam login (not API tokens) set feature flags on privileged
  # containers, so passing features { nesting = true } fails the API call
  # with a 403. Nesting is enabled via the root-SSH script below
  # (update_pm_container_config.sh), like the other privileged-only
  # config lines, and applied with a reboot.

  cpu {
    cores = var.container.cpu_cores
  }

  memory {
    dedicated = var.container.memory_mb
    swap      = var.container.swap_mb
  }

  operating_system {
    template_file_id = local.template_file_id
    type             = "ubuntu"
  }

  initialization {
    hostname = var.container.hostname

    # Omitted when dns_servers is null, so the container inherits the
    # Proxmox host's resolvers instead of hardcoded ones.
    dynamic "dns" {
      for_each = var.container.dns_servers != null ? [var.container.dns_servers] : []
      content {
        servers = dns.value
      }
    }

    ip_config {
      ipv4 {
        address = var.container.ipv4_cidr
        gateway = var.container.ipv4_gateway
      }
    }

    user_account {
      keys = [
        trimspace(tls_private_key.ubuntu_container_key.public_key_openssh)
      ]
      password = random_password.ubuntu_container_password.result
    }
  }

  disk {
    datastore_id = var.container.disk_datastore_id
    size         = var.container.disk_size_gb
  }

  network_interface {
    name     = "eth0"
    bridge   = var.container.network_bridge
    enabled  = true
    firewall = var.container.network_firewall
  }
}

resource "terraform_data" "update_proxmox_container_config" {
  triggers_replace = [
    proxmox_virtual_environment_container.omni_container.id,
    filesha256(local.update_pm_script_path),
  ]

  provisioner "file" {
    source      = local.update_pm_script_path
    destination = "/root/.update_pm_container_${var.container.vm_id}.sh"

    connection {
      type     = "ssh"
      user     = var.proxmox.ssh_username
      host     = var.proxmox.ip
      agent    = var.proxmox.ssh_use_agent
      password = var.proxmox.ssh_use_agent ? null : var.proxmox.root_password
    }
  }

  provisioner "remote-exec" {
    inline = [
      "chmod 700 /root/.update_pm_container_${var.container.vm_id}.sh",
      "VM_ID=${var.container.vm_id} UNPRIVILEGED=${var.container.unprivileged} /root/.update_pm_container_${var.container.vm_id}.sh",
    ]

    connection {
      type     = "ssh"
      user     = var.proxmox.ssh_username
      host     = var.proxmox.ip
      agent    = var.proxmox.ssh_use_agent
      password = var.proxmox.ssh_use_agent ? null : var.proxmox.root_password
    }
  }

  depends_on = [proxmox_virtual_environment_container.omni_container]
}

resource "terraform_data" "prepare_container" {
  triggers_replace = [
    proxmox_virtual_environment_container.omni_container.id,
  ]

  provisioner "remote-exec" {
    inline = [
      "mkdir -p /etc/omni/certs /var/lib/omni/etcd /var/lib/omni/sqlite",
      "apt-get update -qq",
      "DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl gnupg ca-certificates",
    ]

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  depends_on = [terraform_data.update_proxmox_container_config]
}

resource "terraform_data" "upload_certs" {
  for_each = local.cert_files

  triggers_replace = [
    proxmox_virtual_environment_container.omni_container.id,
    filesha256("${local.certs_path}/${each.value}"),
  ]

  provisioner "file" {
    source      = "${local.certs_path}/${each.value}"
    destination = "/etc/omni/certs/${each.value}"

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  depends_on = [terraform_data.prepare_container]
}

resource "terraform_data" "etcd_encryption_key_generate" {
  triggers_replace = [
    proxmox_virtual_environment_container.omni_container.id,
    filesha256(local.generate_etcd_gpg_path),
  ]

  provisioner "remote-exec" {
    script = local.generate_etcd_gpg_path

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  depends_on = [terraform_data.prepare_container]
}

# In-container nftables firewall (see scripts/configure-firewall.sh):
# input policy drop, SSH and the Omni service ports only reachable from
# container.firewall_trusted_cidrs. Runs before Omni is launched so the
# service is never briefly exposed on an unfiltered network.
resource "terraform_data" "configure_omni_firewall" {
  triggers_replace = [
    proxmox_virtual_environment_container.omni_container.id,
    filesha256(local.firewall_script),
    tostring(var.container.firewall_enabled),
    join(",", sort(var.container.firewall_trusted_cidrs)),
  ]

  provisioner "file" {
    source      = local.firewall_script
    destination = "/usr/local/bin/configure-firewall.sh"

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  provisioner "remote-exec" {
    inline = [
      "chmod 755 /usr/local/bin/configure-firewall.sh",
      "FIREWALL_ENABLED=${var.container.firewall_enabled} TRUSTED_CIDRS='${join(" ", var.container.firewall_trusted_cidrs)}' /usr/local/bin/configure-firewall.sh",
    ]

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  depends_on = [terraform_data.prepare_container]
}

resource "terraform_data" "launch_omni" {
  triggers_replace = [
    proxmox_virtual_environment_container.omni_container.id,
    filesha256(local.launch_omni_script),
    sha256(local.omni_env_content),
    sha256(local.omni_secret_env_content),
    join(",", [for f in sort(tolist(local.cert_files)) : filesha256("${local.certs_path}/${f}")]),
  ]

  provisioner "file" {
    content     = "${local.omni_env_content}\n"
    destination = "/etc/omni/omni.env"

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  provisioner "file" {
    content     = local.omni_secret_env_content
    destination = "/etc/omni/secret.env"

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  provisioner "file" {
    source      = local.launch_omni_script
    destination = "/usr/local/bin/launch-omni.sh"

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  provisioner "remote-exec" {
    inline = [
      "chmod 600 /etc/omni/omni.env",
      "chmod 600 /etc/omni/secret.env",
      "chmod 755 /usr/local/bin/launch-omni.sh",
      "/usr/local/bin/launch-omni.sh",
    ]

    connection {
      type        = "ssh"
      user        = "root"
      private_key = tls_private_key.ubuntu_container_key.private_key_pem
      host        = local.container_ip
    }
  }

  depends_on = [
    terraform_data.upload_certs,
    terraform_data.etcd_encryption_key_generate,
  ]
}

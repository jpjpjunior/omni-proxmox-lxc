variable "proxmox" {
  description = "Mirrors the root variable; see ../../variables.tf for documentation"
  type = object({
    ip                    = string
    node_name             = optional(string, "pve")
    api_token             = string
    root_password         = optional(string, "")
    insecure              = optional(bool, true)
    ssh_username          = optional(string, "root")
    ssh_use_agent         = optional(bool, false)
    template_datastore_id = optional(string, "local")
  })
  sensitive = true
}

variable "container" {
  description = "Mirrors the root variable; see ../../variables.tf for documentation"
  type = object({
    vm_id                       = optional(number, 200)
    hostname                    = optional(string, "omni")
    cpu_cores                   = optional(number, 2)
    memory_mb                   = optional(number, 4096)
    swap_mb                     = optional(number, 512)
    disk_datastore_id           = string
    disk_size_gb                = optional(number, 20)
    ipv4_cidr                   = string
    ipv4_gateway                = string
    dns_servers                 = optional(list(string))
    network_bridge              = optional(string, "vmbr0")
    network_firewall            = optional(bool, false)
    firewall_enabled            = optional(bool, true)
    firewall_trusted_cidrs      = optional(list(string), ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"])
    unprivileged                = optional(bool, false)
    existing_template_file_id   = optional(string, "")
    template_download_url       = optional(string, "https://cloud-images.ubuntu.com/releases/noble/release-20261017/ubuntu-24.04-server-cloudimg-amd64-root.tar.xz")
    template_checksum           = optional(string, "ec6972af8ea2bd05c55299d204e5ae3f91769b84cfaec7395639d236a39f9a03")
    template_checksum_algorithm = optional(string, "sha256")
  })
}

variable "omni_config" {
  description = "Mirrors the root variable; see ../../variables.tf for documentation"
  type = object({
    version            = optional(string, "1.14.1")
    target_platform    = optional(string, "linux")
    arch               = optional(string, "amd64")
    name               = optional(string, "onprem-omni")
    api_url            = string
    initial_users      = string
    eula_accept_name   = string
    eula_accept_email  = string
    auth_type          = optional(string, "oidc")
    auth0_domain       = optional(string, "")
    auth0_client_id    = optional(string, "")
    oidc_provider_url  = optional(string, "")
    oidc_client_id     = optional(string, "")
    oidc_client_secret = optional(string, "")
  })
  sensitive = true
}

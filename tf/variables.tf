variable "proxmox" {
  description = "Proxmox node connection and authentication settings (API token + SSH root ticket)"
  type = object({
    ip                    = string
    node_name             = optional(string, "pve")
    api_token             = string
    root_password         = string
    insecure              = optional(bool, true)
    ssh_username          = optional(string, "root")
    ssh_use_agent         = optional(bool, false)
    template_datastore_id = optional(string, "local")
  })
  sensitive = true

  validation {
    condition     = var.proxmox.ssh_username == "root"
    error_message = "proxmox.ssh_username must be \"root\" when ssh.root_ticket = true is enabled."
  }
}

variable "container" {
  description = "LXC container specifications and networking"
  type = object({
    vm_id                     = optional(number, 200)
    hostname                  = optional(string, "omni")
    cpu_cores                 = optional(number, 2)
    memory_mb                 = optional(number, 4096)
    swap_mb                   = optional(number, 512)
    disk_datastore_id         = string
    disk_size_gb              = optional(number, 20)
    ipv4_cidr                 = string
    ipv4_gateway              = string
    dns_servers               = optional(list(string), ["10.10.10.10", "10.10.10.11"])
    network_bridge            = optional(string, "vmbr0")
    network_firewall          = optional(bool, false)
    existing_template_file_id = optional(string, "")
    template_download_url     = optional(string, "https://cloud-images.ubuntu.com/releases/noble/release/ubuntu-24.04-server-cloudimg-amd64-root.tar.xz")
  })
}

variable "omni_config" {
  description = "Sidero Omni configuration"
  type = object({
    version            = optional(string, "1.14.1")
    target_platform    = optional(string, "linux")
    arch               = optional(string, "amd64")
    name               = optional(string, "onprem-omni")
    api_url            = string
    initial_users      = string
    eula_accept_name   = string
    eula_accept_email  = string
    auth_type          = optional(string, "oidc") # "oidc" or "auth0"
    auth0_domain       = optional(string, "")
    auth0_client_id    = optional(string, "")
    oidc_provider_url  = optional(string, "")
    oidc_client_id     = optional(string, "")
    oidc_client_secret = optional(string, "")
  })
  sensitive = true

  validation {
    condition     = contains(["oidc", "auth0"], var.omni_config.auth_type)
    error_message = "omni_config.auth_type must be either \"oidc\" or \"auth0\"."
  }
}
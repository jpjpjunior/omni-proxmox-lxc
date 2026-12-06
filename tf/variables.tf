variable "proxmox" {
  description = "Proxmox node connection and authentication settings (API token + SSH credentials)"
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

  validation {
    condition     = var.proxmox.ssh_username == "root"
    error_message = "proxmox.ssh_username must be \"root\" (the module's provisioners connect to the Proxmox host as root)."
  }

  validation {
    condition     = var.proxmox.ssh_use_agent || var.proxmox.root_password != ""
    error_message = "proxmox.root_password must be set when proxmox.ssh_use_agent is false (the module's provisioners use password SSH to the host)."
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
    dns_servers               = optional(list(string)) # null = inherit the Proxmox host's resolvers
    network_bridge            = optional(string, "vmbr0")
    network_firewall          = optional(bool, false)
    firewall_enabled          = optional(bool, true) # in-container nftables firewall (table omni_fw)
    firewall_trusted_cidrs    = optional(list(string), ["10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16"]) # IPv4 CIDRs allowed to reach SSH + Omni ports
    unprivileged              = optional(bool, false) # EXPERIMENTAL: force-new; see the README before enabling
    existing_template_file_id = optional(string, "")
    template_download_url     = optional(string, "https://cloud-images.ubuntu.com/releases/noble/release-20261017/ubuntu-24.04-server-cloudimg-amd64-root.tar.xz")
    template_checksum         = optional(string, "ec6972af8ea2bd05c55299d204e5ae3f91769b84cfaec7395639d236a39f9a03")
    template_checksum_algorithm = optional(string, "sha256")
  })

  validation {
    condition     = var.container.existing_template_file_id != "" || var.container.template_checksum != ""
    error_message = "container.template_checksum must be set when downloading a template (set it to the SHA256SUMS entry of template_download_url), or use container.existing_template_file_id instead."
  }

  validation {
    condition = alltrue([
      for c in var.container.firewall_trusted_cidrs : can(regex("^(\\d{1,3}\\.){3}\\d{1,3}/\\d{1,2}$", c))
    ])
    error_message = "container.firewall_trusted_cidrs must be a list of IPv4 CIDRs, e.g. [\"192.168.1.0/24\"]."
  }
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

  validation {
    condition     = var.omni_config.auth_type != "oidc" || (var.omni_config.oidc_provider_url != "" && var.omni_config.oidc_client_id != "")
    error_message = "omni_config.oidc_provider_url and omni_config.oidc_client_id must be set when omni_config.auth_type is \"oidc\"."
  }

  validation {
    condition     = var.omni_config.auth_type != "auth0" || (var.omni_config.auth0_domain != "" && var.omni_config.auth0_client_id != "")
    error_message = "omni_config.auth0_domain and omni_config.auth0_client_id must be set when omni_config.auth_type is \"auth0\"."
  }
}

variable "proxmox" {
  type = object({
    ip                    = string
    node_name             = string
    api_token             = string
    root_password         = string
    insecure              = bool
    ssh_username          = string
    ssh_use_agent         = bool
    template_datastore_id = string
  })
  sensitive = true
}

variable "container" {
  type = object({
    vm_id                     = number
    hostname                  = string
    cpu_cores                 = number
    memory_mb                 = number
    swap_mb                   = number
    disk_datastore_id         = string
    disk_size_gb              = number
    ipv4_cidr                 = string
    ipv4_gateway              = string
    dns_servers               = list(string)
    network_bridge            = string
    network_firewall          = bool
    existing_template_file_id = string
    template_download_url     = string
  })
}

variable "omni_config" {
  type = object({
    version            = string
    target_platform    = string
    arch               = string
    name               = string
    api_url            = string
    initial_users      = string
    eula_accept_name   = string
    eula_accept_email  = string
    auth_type          = string
    auth0_domain       = string
    auth0_client_id    = string
    oidc_provider_url  = string
    oidc_client_id     = string
    oidc_client_secret = string
  })
  sensitive = true
}

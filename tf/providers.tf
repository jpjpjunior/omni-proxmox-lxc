provider "proxmox" {
  endpoint  = "https://${var.proxmox.ip}:8006"
  api_token = var.proxmox.api_token
  insecure  = var.proxmox.insecure

  ssh {
    agent    = var.proxmox.ssh_use_agent
    username = var.proxmox.ssh_username
    password = var.proxmox.ssh_use_agent ? null : var.proxmox.root_password
  }
}

module "omni-container" {
  source = "./modules/omni-container"

  proxmox     = var.proxmox
  container   = var.container
  omni_config = var.omni_config
}

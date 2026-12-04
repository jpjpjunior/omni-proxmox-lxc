output "container_ip" {
  value = module.omni-container.container_ip
}

output "omni_url" {
  value = module.omni-container.omni_url
}

output "omni_account_id" {
  value = module.omni-container.omni_account_id
}

output "ubuntu_container_public_key" {
  value = module.omni-container.ubuntu_container_public_key
}

output "ubuntu_container_private_key" {
  value     = module.omni-container.ubuntu_container_private_key
  sensitive = true
}

output "ubuntu_container_password" {
  value     = module.omni-container.ubuntu_container_password
  sensitive = true
}

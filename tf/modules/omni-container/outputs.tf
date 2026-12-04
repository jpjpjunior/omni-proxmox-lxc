output "container_ip" {
  value = local.container_ip
}

output "omni_url" {
  value = nonsensitive(local.api_url)
}

output "omni_account_id" {
  value = random_uuid.omni_account_id.result
}

output "ubuntu_container_private_key" {
  value     = tls_private_key.ubuntu_container_key.private_key_pem
  sensitive = true
}

output "ubuntu_container_public_key" {
  value = tls_private_key.ubuntu_container_key.public_key_openssh
}

output "ubuntu_container_password" {
  value     = random_password.ubuntu_container_password.result
  sensitive = true
}

output "secret_name" {
  description = "The name of the Secret with the client credentials"
  value       = "positron-${var.name}"
  depends_on  = [terraform_data.ready]
}

output "client_uid" {
  description = "Changes when the client is recreated, for resources that copy the credentials"
  value       = kubectl_manifest.client.uid
  depends_on  = [terraform_data.ready]
}

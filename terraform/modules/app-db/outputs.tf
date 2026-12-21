output "secret_name" {
  description = "Name of the Secret with the database credentials"
  value       = "postgres-${var.name}"
  depends_on  = [terraform_data.ready]
}

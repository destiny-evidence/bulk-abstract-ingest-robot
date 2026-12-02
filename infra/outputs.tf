output "identity_client_id" {
  description = "Client ID of the robots' managed identity"
  value       = azurerm_user_assigned_identity.app.client_id
}

output "container_app_names" {
  value = { for k, a in azurerm_container_app.robot : k => a.name }
}

output "db_host" {
  description = "FQDN of the metadata cache database, e.g. for inserting search_ingest rows"
  value       = azurerm_postgresql_flexible_server.this.fqdn
}

output "db_password" {
  description = "Password of the metadata cache database user (terraform output -raw db_password)"
  value       = random_password.db.result
  sensitive   = true
}

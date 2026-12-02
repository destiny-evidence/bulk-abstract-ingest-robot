output "identity_client_id" {
  description = "Client ID of the robots' managed identity"
  value       = azurerm_user_assigned_identity.app.client_id
}

output "container_app_names" {
  value = { for k, a in azurerm_container_app.robot : k => a.name }
}

output "postgresql_server_fqdn" {
  description = "FQDN of the PostgreSQL Flexible Server (resolves only inside the VNet)"
  value       = azurerm_postgresql_flexible_server.this.fqdn
}

# Replaces the compose `postgres` service, after taxonomy-builder/infra/app/database.tf:
# VNet-integrated (delegated subnet + private DNS zone), no public endpoint,
# password and Entra ID authentication.
#
# compose `init.sql` is a no-op (SQLModel creates the tables on robot start-up),
# so nothing replaces it.

data "azuread_group" "db_crud_group" {
  object_id = var.db_crud_group_id
}

data "azuread_group" "db_admin_group" {
  object_id = var.db_admin_group_id
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                          = "${local.name}-psqlflexibleserver"
  resource_group_name           = azurerm_resource_group.this.name
  location                      = azurerm_resource_group.this.location
  version                       = var.db_version
  delegated_subnet_id           = azurerm_subnet.db.id
  private_dns_zone_id           = azurerm_private_dns_zone.db.id
  public_network_access_enabled = false
  administrator_login           = var.db_admin_login
  administrator_password        = var.db_admin_password
  zone                          = "1"
  backup_retention_days         = 7

  storage_mb   = var.db_storage_mb
  storage_tier = var.db_storage_tier
  sku_name     = var.db_sku_name

  authentication {
    password_auth_enabled         = true
    active_directory_auth_enabled = true
    tenant_id                     = data.azurerm_subscription.current.tenant_id
  }

  depends_on = [azurerm_private_dns_zone_virtual_network_link.db]
  tags       = local.minimum_resource_tags

  lifecycle {
    ignore_changes = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "this" {
  name      = var.db_name
  server_id = azurerm_postgresql_flexible_server.this.id
  collation = "en_US.utf8"
  charset   = "UTF8"

  lifecycle {
    prevent_destroy = true
  }
}

resource "azurerm_postgresql_flexible_server_active_directory_administrator" "admin" {
  server_name         = azurerm_postgresql_flexible_server.this.name
  resource_group_name = azurerm_resource_group.this.name
  tenant_id           = data.azurerm_subscription.current.tenant_id
  object_id           = var.db_admin_group_id
  principal_name      = data.azuread_group.db_admin_group.display_name
  principal_type      = "Group"
}

# Prepares managed identity auth for the robots; they still use the password for
# now, because app/db/engine.py only supports password auth.
resource "azuread_group_member" "app_to_db_crud" {
  group_object_id  = data.azuread_group.db_crud_group.object_id
  member_object_id = azurerm_user_assigned_identity.app.principal_id
}

# Server parameters for audit and troubleshooting (Trivy AZU-0019, AZU-0021, AZU-0024).
# All three are dynamic, so changing them does not restart the server.
resource "azurerm_postgresql_flexible_server_configuration" "log_connections" {
  name      = "log_connections"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "on"
}

resource "azurerm_postgresql_flexible_server_configuration" "log_checkpoints" {
  name      = "log_checkpoints"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "on"
}

resource "azurerm_postgresql_flexible_server_configuration" "connection_throttling" {
  name      = "connection_throttle.enable"
  server_id = azurerm_postgresql_flexible_server.this.id
  value     = "on"
}

# Replaces the compose `postgres` service. A managed server rather than a sidecar
# container: Container Apps volumes are either ephemeral (EmptyDir) or Azure Files
# (SMB, unsuitable for a Postgres data directory), and operators/the importer need
# to reach the database to insert `search_ingest` rows.
#
# compose `init.sql` is a no-op (SQLModel creates the tables on robot start-up),
# so nothing replaces it.

resource "random_password" "db" {
  length  = 32
  special = false
}

resource "azurerm_postgresql_flexible_server" "this" {
  name                = "psql-${local.name}"
  resource_group_name = azurerm_resource_group.this.name
  location            = azurerm_resource_group.this.location
  version             = var.db_version
  sku_name            = var.db_sku_name
  storage_mb          = var.db_storage_mb

  administrator_login    = var.db_user
  administrator_password = random_password.db.result

  backup_retention_days         = 7
  public_network_access_enabled = true
  tags                          = local.minimum_resource_tags

  # Azure picks a zone on creation; without this every plan would try to move it.
  lifecycle {
    ignore_changes = [zone]
  }
}

resource "azurerm_postgresql_flexible_server_database" "this" {
  name      = var.db_name
  server_id = azurerm_postgresql_flexible_server.this.id
  charset   = "UTF8"
  collation = "en_US.utf8"
}

# 0.0.0.0 is Azure's convention for "allow connections from Azure services",
# which covers the Consumption-profile container apps and jobs (no fixed egress IP).
resource "azurerm_postgresql_flexible_server_firewall_rule" "azure_services" {
  name             = "AllowAzureServices"
  server_id        = azurerm_postgresql_flexible_server.this.id
  start_ip_address = "0.0.0.0"
  end_ip_address   = "0.0.0.0"
}

# Operators and the Academic API Importer, which insert `search_ingest` rows.
resource "azurerm_postgresql_flexible_server_firewall_rule" "extra" {
  for_each = var.db_allowed_ip_ranges

  name             = each.key
  server_id        = azurerm_postgresql_flexible_server.this.id
  start_ip_address = each.value.start
  end_ip_address   = each.value.end
}

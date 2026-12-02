# Private networking, after taxonomy-builder/infra/app/network.tf: the database
# only has a private address inside this VNet, and the container app environment
# is injected into the same VNet so the robots and SQL jobs can reach it.

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = ["10.0.0.0/16"]

  tags = local.minimum_resource_tags
}

# Database subnet
resource "azurerm_network_security_group" "db" {
  name                = "nsg-${local.name}-db"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name

  tags = local.minimum_resource_tags
}

resource "azurerm_subnet" "db" {
  name                 = "sn-${local.name}-db"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.0.2.0/24"]

  # Required by PostgreSQL flexible server for WAL upload to Azure Storage.
  # https://learn.microsoft.com/en-us/azure/postgresql/network/concepts-networking-private
  service_endpoint {
    service = "Microsoft.Storage"
  }

  delegation {
    name = "fs"
    service_delegation {
      name = "Microsoft.DBforPostgreSQL/flexibleServers"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
      ]
    }
  }
}

resource "azurerm_subnet_network_security_group_association" "db" {
  subnet_id                 = azurerm_subnet.db.id
  network_security_group_id = azurerm_network_security_group.db.id
}

resource "azurerm_private_dns_zone" "db" {
  name                = "${local.name}.postgres.database.azure.com"
  resource_group_name = azurerm_resource_group.this.name

  tags = local.minimum_resource_tags

  lifecycle {
    ignore_changes = [tags["Created by"]]
  }
}

resource "azurerm_private_dns_zone_virtual_network_link" "db" {
  name                  = "${local.name}-db-vnl"
  private_dns_zone_name = azurerm_private_dns_zone.db.name
  virtual_network_id    = azurerm_virtual_network.this.id
  resource_group_name   = azurerm_resource_group.this.name
  depends_on            = [azurerm_subnet.db]

  tags = local.minimum_resource_tags

  lifecycle {
    ignore_changes = [tags["Created by"]]
  }
}

# Container app environment subnet (robots and SQL jobs)
resource "azurerm_subnet" "apps" {
  name                 = "sn-${local.name}-apps"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = ["10.0.4.0/23"]

  delegation {
    name = "apps"
    service_delegation {
      name = "Microsoft.App/environments"
      actions = [
        "Microsoft.Network/virtualNetworks/subnets/join/action",
      ]
    }
  }
}

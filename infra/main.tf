# Azure Container Apps equivalent of compose.yaml:
#
#   postgres                  -> private azurerm_postgresql_flexible_server (postgres.tf, network.tf)
#   match / enhance / queue   -> one container app each (azurerm_container_app.robot)
#   sql-cron                  -> one scheduled container app job per script (azurerm_container_app_job.sql)
#   locks-init + bind mount   -> dropped; the queue runner creates TRANSFER_LOCKS_PATH itself,
#                                and the queue app runs a single replica, so local locks suffice
#   extra_hosts               -> dropped; only needed for a database on the Docker host

data "azurerm_subscription" "current" {}

data "azuread_client_config" "current" {}

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.name}"
  location = var.region
  tags     = merge({ "Budget Code" = var.budget_code }, local.minimum_resource_tags)
}

data "azurerm_container_registry" "this" {
  name                = var.shared_container_registry_name
  resource_group_name = var.shared_resource_group_name
}

resource "azurerm_user_assigned_identity" "app" {
  name                = local.name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.minimum_resource_tags
}

resource "azurerm_role_assignment" "app_acr_pull" {
  principal_id         = azurerm_user_assigned_identity.app.principal_id
  scope                = data.azurerm_container_registry.this.id
  role_definition_name = "AcrPull"
}

resource "azurerm_log_analytics_workspace" "this" {
  name                = local.name
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  sku                 = "PerGB2018"
  retention_in_days   = 30
  tags                = local.minimum_resource_tags
}

resource "azurerm_container_app_environment" "this" {
  name                       = local.name
  location                   = azurerm_resource_group.this.location
  resource_group_name        = azurerm_resource_group.this.name
  logs_destination           = "log-analytics"
  log_analytics_workspace_id = azurerm_log_analytics_workspace.this.id
  # Puts the robots and SQL jobs in the VNet, where the database's private DNS name resolves.
  infrastructure_subnet_id = azurerm_subnet.apps.id
  tags                     = local.minimum_resource_tags

  workload_profile {
    name                  = "Consumption"
    workload_profile_type = "Consumption"
  }
}

# --- Robots (compose services match / enhance / queue) ---

locals {
  # Read by the pydantic settings in app/util/config.py.
  shared_env = {
    ENV            = var.environment
    BASE_URL       = var.destiny_repository_url
    ROBOT_ID       = var.robot_id
    KEYCLOAK_ID    = var.keycloak_id
    KEYCLOAK_URL   = var.keycloak_url
    KEYCLOAK_REALM = var.keycloak_realm
    DB_HOST        = azurerm_postgresql_flexible_server.this.fqdn
    DB_PORT        = "5432"
    DB_NAME        = azurerm_postgresql_flexible_server_database.this.name
    DB_USER        = var.db_admin_login
  }

  robot_env = {
    queue = { TRANSFER_LOCKS_PATH = "/app/.data/locks" }
  }
}

resource "azurerm_container_app" "robot" {
  for_each = var.robots

  name                         = local.robot_app_names[each.key]
  resource_group_name          = azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.this.id
  revision_mode                = "Single"
  workload_profile_name        = "Consumption"
  tags                         = local.minimum_resource_tags

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.app.id]
  }

  registry {
    server   = data.azurerm_container_registry.this.login_server
    identity = azurerm_user_assigned_identity.app.id
  }

  secret {
    name  = "robot-secret"
    value = var.robot_secret
  }

  secret {
    name  = "keycloak-secret"
    value = var.keycloak_secret
  }

  secret {
    name  = "db-password"
    value = var.db_admin_password
  }

  template {
    min_replicas = each.value.replicas
    max_replicas = each.value.replicas

    container {
      name = each.key

      # Placeholder only. The deploy workflow owns the image from then on, and
      # the lifecycle block below stops Terraform reverting it.
      image  = "mcr.microsoft.com/k8se/quickstart:latest"
      memory = each.value.memory
      # Container Apps requires cpu, and couples it to memory (0.5 vCPU per 1Gi).
      cpu = tonumber(trimsuffix(each.value.memory, "Gi")) / 2
      # The image puts /app/.venv/bin on PATH, so `uv run` (as in compose) is not needed.
      command = ["python", "run_robot.py", each.key]

      dynamic "env" {
        for_each = merge(
          local.shared_env,
          lookup(local.robot_env, each.key, {}),
          var.extra_env,
          each.value.extra_env,
        )
        content {
          name  = env.key
          value = tostring(env.value)
        }
      }

      env {
        name        = "ROBOT_SECRET"
        secret_name = "robot-secret"
      }

      env {
        name        = "KEYCLOAK_SECRET"
        secret_name = "keycloak-secret"
      }

      env {
        name        = "DB_PASSWORD"
        secret_name = "db-password"
      }
    }
  }

  # The deploy workflow, not Terraform, owns which image tag is live.
  lifecycle {
    ignore_changes = [template[0].container[0].image]
  }

  # The robots create the schema on start-up, so the database must exist first.
  depends_on = [
    azurerm_role_assignment.app_acr_pull,
    azurerm_postgresql_flexible_server_database.this,
  ]
}

# --- Monitoring SQL (compose service sql-cron) ---

resource "azurerm_container_app_job" "sql" {
  for_each = local.sql_jobs

  name                         = local.sql_job_names[each.key]
  location                     = azurerm_resource_group.this.location
  resource_group_name          = azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.this.id
  workload_profile_name        = "Consumption"
  replica_timeout_in_seconds   = each.value.timeout_seconds
  replica_retry_limit          = 0
  tags                         = local.minimum_resource_tags

  secret {
    name  = "db-password"
    value = var.db_admin_password
  }

  template {
    container {
      name = each.key
      # Ships psql, so nothing is installed per run (compose runs `apk add` once at start).
      image  = "postgres:${var.db_version}-alpine"
      cpu    = 0.25
      memory = "0.5Gi"

      # The SQL arrives via an env var, so no volume or custom image is needed.
      command = ["/bin/sh", "-c", "printf '%s\\n' \"$SQL\" | psql -q -v ON_ERROR_STOP=1 -f -"]

      env {
        name  = "SQL"
        value = file(each.value.script)
      }

      env {
        name  = "PGHOST"
        value = azurerm_postgresql_flexible_server.this.fqdn
      }

      env {
        name  = "PGDATABASE"
        value = azurerm_postgresql_flexible_server_database.this.name
      }

      env {
        name  = "PGUSER"
        value = var.db_admin_login
      }

      env {
        name        = "PGPASSWORD"
        secret_name = "db-password"
      }

      env {
        name  = "PGSSLMODE"
        value = "require"
      }

      # Keeps the per-minute `CREATE TABLE IF NOT EXISTS` notice out of the logs.
      env {
        name  = "PGOPTIONS"
        value = "-c client_min_messages=warning"
      }
    }
  }

  schedule_trigger_config {
    cron_expression          = each.value.cron
    parallelism              = 1
    replica_completion_count = 1
  }

  # tracking.sql reads tables that the robots create on first start.
  depends_on = [azurerm_container_app.robot]
}

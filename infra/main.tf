# Deploys the robot into Azure Container Apps as the native equivalent of compose.yaml.
# Docker Compose itself cannot run inside Container Apps (no privileged/Docker-in-Docker support).
#
#   compose.yaml                       -> this setup
#   postgres (volume, healthcheck)     -> `postgres` sidecar in the same container app
#                                         (EmptyDir volume + TCP readiness probe)
#   match / enhance / queue            -> one container per mode in the same container app;
#                                         containers in one app share a network namespace, so
#                                         they reach postgres on localhost, exactly like compose
#   sql-cron (crond sidecar)           -> two azurerm_container_app_job cron jobs
#   locks-init + bind mount for locks  -> TRANSFER_LOCKS_PATH env var (the app mkdirs the
#                                         directory itself; the container filesystem is writable)
#   extra_hosts host.docker.internal   -> dropped; nothing in app/ uses it
#   postgres init.sql                  -> dropped; the script is a no-op (tables are created by SQLModel)
#
# Deliberate differences from compose:
#   * Postgres data is on an EmptyDir volume: it survives restarts of the app but NOT a
#     re-deletion/rescheduling. This DB is a metadata cache, so the cost of a wipe is re-fetching
#     references. If that stops being acceptable, move to Azure Database for PostgreSQL.
#   * Containers run as the image's default user (root) — azurerm 4.28 has no run_as_user field.
#   * Cron jobs run in separate pods, so they reach postgres via the app's environment-internal
#     FQDN; that is why the app has an internal TCP ingress on 5432.
#
# Migration note: this file replaces the `app.terraform.io/destiny-evidence/container-app/azure`
# module. The first plan will show the module-managed resources being destroyed and these
# created in their place — review the plan, or `terraform import` before applying if you want
# to keep the existing app.

# This is where the container app will pull images from
data "azurerm_container_registry" "destiny_shared_infra" {
  name                = var.container_registry_name
  resource_group_name = var.container_registry_resource_group_name
}

resource "azurerm_resource_group" "this" {
  name     = "rg-${var.app_name}-${var.environment}"
  location = "swedencentral"
}

# User assigned identity: used both for authenticating the robot against the
# destiny repository and for pulling the robot image from ACR.
resource "azurerm_user_assigned_identity" "this" {
  location            = azurerm_resource_group.this.location
  name                = var.app_name
  resource_group_name = azurerm_resource_group.this.name
}

resource "azurerm_role_assignment" "acr_pull" {
  scope                = data.azurerm_container_registry.destiny_shared_infra.id
  role_definition_name = "AcrPull"
  principal_id         = azurerm_user_assigned_identity.this.principal_id
}

resource "azurerm_container_app_environment" "this" {
  name                = "cae-${var.app_name}-${var.environment}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
}

locals {
  robot_image = "${data.azurerm_container_registry.destiny_shared_infra.login_server}/${var.image_repository}:${var.image_tag}"

  # The compose service names resolve to localhost here because the robot and
  # postgres containers share one network namespace.
  robot_env = {
    ENV = var.environment

    # Environment variables are read by the robot's pydantic settings (app/util/config.py).
    BASE_URL = var.destiny_repository_url
    ROBOT_ID = var.robot_id

    KEYCLOAK_ID    = var.keycloak_id
    KEYCLOAK_URL   = var.keycloak_url
    KEYCLOAK_REALM = var.keycloak_realm

    DB_HOST = "localhost"
    DB_PORT = tostring(var.db_port)
    DB_NAME = var.db_name
    DB_USER = var.db_user

    # Lets azure-identity pick the user assigned identity, like the module did before.
    AZURE_CLIENT_ID = azurerm_user_assigned_identity.this.client_id

    OTEL_SERVICE_NAME                                = "${var.app_name}-${var.environment}"
    OTEL_TRACES_EXPORTER                             = "otlp"
    OTEL_LOGS_EXPORTER                               = "otlp"
    OTEL_EXPORTER_OTLP_PROTOCOL                      = "http/protobuf"
    OTEL_EXPORTER_OTLP_ENDPOINT                      = var.honeycomb_endpoint
    OTEL_PYTHON_LOGGING_AUTO_INSTRUMENTATION_ENABLED = "true"
  }

  # compose runs one container per mode; same here. `queue` additionally stores its
  # file locks on the (writable, ephemeral) container filesystem.
  robot_modes = {
    match   = {}
    enhance = {}
    queue   = { TRANSFER_LOCKS_PATH = "/app/.data/locks" }
  }
}

resource "azurerm_container_app" "this" {
  name                         = "${var.app_name}-${var.environment}"
  container_app_environment_id = azurerm_container_app_environment.this.id
  resource_group_name          = azurerm_resource_group.this.name
  revision_mode                = "Single"

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.this.id]
  }

  registry {
    server   = data.azurerm_container_registry.destiny_shared_infra.login_server
    identity = azurerm_user_assigned_identity.this.id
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
    value = var.db_password
  }

  secret {
    name  = "honeycomb-api-header"
    value = "x-honeycomb-team=${var.honeycomb_api_key}"
  }

  secret {
    name  = "honeycomb-metrics-api-header"
    value = "x-honeycomb-team=${var.honeycomb_api_key},x-honeycomb-dataset=metrics-robots"
  }

  template {
    # One replica keeps the postgres sidecar single-instance and keeps the
    # queue's file locks meaningful — same topology as compose.
    min_replicas = 1
    max_replicas = 1

    volume {
      name         = "pgdata"
      storage_type = "EmptyDir"
    }

    # Defined first: Container Apps start containers in definition order and
    # wait for each to report ready, so postgres (readiness = TCP 5432, the
    # provider has no exec probes) is up before the robot containers connect.
    # Mirrors the `depends_on: service_healthy` gating in compose.yaml.
    container {
      name   = "postgres"
      image  = "postgres:18-alpine"
      cpu    = 1.0
      memory = "2.0Gi"

      env {
        name  = "POSTGRES_DB"
        value = var.db_name
      }

      env {
        name  = "POSTGRES_USER"
        value = var.db_user
      }

      env {
        name        = "POSTGRES_PASSWORD"
        secret_name = "db-password"
      }

      env {
        name  = "PGOPTIONS"
        value = "-c client_min_messages=warning"
      }

      volume_mounts {
        name = "pgdata"
        path = "/var/lib/postgresql"
      }

      readiness_probe {
        transport               = "TCP"
        port                    = 5432
        interval_seconds        = 5
        failure_count_threshold = 1
        success_count_threshold = 1
      }
    }

    dynamic "container" {
      for_each = local.robot_modes
      content {
        name    = container.key
        image   = local.robot_image
        cpu     = 0.5
        memory  = "1.0Gi"
        command = ["uv", "run", "--no-dev", "python", "run_robot.py", container.key]

        dynamic "env" {
          for_each = merge(local.robot_env, container.value)
          content {
            name  = env.key
            value = env.value
          }
        }

        env {
          name        = "DB_PASSWORD"
          secret_name = "db-password"
        }
      }
    }
  }

  # Internal-only ingress so the cron job pods (separate pods) can reach the
  # postgres sidecar at the app's FQDN; the robot containers use localhost.
  ingress {
    external_enabled = false
    transport        = "tcp"
    target_port      = 5432
    exposed_port     = 5432

    traffic_weight {
      latest_revision = true
      percentage      = 100
    }
  }
}

# --- Monitoring SQL jobs (the compose `sql-cron` service as native cron jobs) ---

locals {
  db_fqdn   = "${azurerm_container_app.this.name}.${azurerm_container_app_environment.this.default_domain}"
  psql_args = "-q -v ON_ERROR_STOP=1 -h ${local.db_fqdn} -p ${var.db_port} -U ${var.db_user} -d ${var.db_name}"

  # Like compose, psql is installed at container start and the SQL runs over stdin,
  # so no volume is needed. Errors stop the run (ON_ERROR_STOP) and surface in the
  # job logs instead of being swallowed by cron as in compose.
  psql_jobs = {
    tracking = {
      cron                       = "* * * * *" # every minute, same as compose
      replica_timeout_in_seconds = 300
      script                     = "${path.module}/../scripts/tracking.sql"
    }
    compact = {
      cron                       = "0 10 * * *" # daily at 10:00 UTC, same as compose
      replica_timeout_in_seconds = 3600
      script                     = "${path.module}/../scripts/compact.sql"
    }
  }
}

resource "azurerm_container_app_job" "sql" {
  for_each                     = local.psql_jobs
  name                         = "${var.app_name}-${var.environment}-${each.key}"
  location                     = azurerm_resource_group.this.location
  resource_group_name          = azurerm_resource_group.this.name
  container_app_environment_id = azurerm_container_app_environment.this.id
  replica_timeout_in_seconds   = each.value.replica_timeout_in_seconds

  secret {
    name  = "db-password"
    value = var.db_password
  }

  template {
    container {
      name   = each.key
      image  = "alpine:latest"
      cpu    = 0.25
      memory = "0.5Gi"

      # psql reads the SQL from stdin; `<<-` strips the heredoc indentation so
      # the closing `SQL` delimiter lands at column 0 for the shell.
      command = ["/bin/sh", "-c", <<-EOT
        apk add --no-cache postgresql-client > /dev/null
        exec psql ${local.psql_args} <<'SQL'
        ${file(each.value.script)}
        SQL
      EOT
      ]

      env {
        name  = "PGOPTIONS"
        value = "-c client_min_messages=warning"
      }

      env {
        name        = "PGPASSWORD"
        secret_name = "db-password"
      }
    }
  }

  schedule_trigger_config {
    cron_expression          = each.value.cron
    parallelism              = 1
    replica_completion_count = 1
  }
}

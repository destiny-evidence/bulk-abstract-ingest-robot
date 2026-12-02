variable "app_name" {
  description = "Name for the shared resources (resource group, identity, environment, database) and the ACR image repository. Container apps are named separately."
  type        = string
  default     = "bulk-abstract-ingest-robot"
}

variable "environment" {
  description = "The environment this stack is being deployed to. Also passed to the app as ENV, whose enum (app/util/config.py) has no `production`."
  type        = string
  validation {
    condition     = contains(["development", "staging"], var.environment)
    error_message = "Allowed values for environment are \"development\" or \"staging\"."
  }
}

variable "region" {
  description = "The Azure region resources will be deployed into"
  type        = string
  default     = "swedencentral"
}

variable "budget_code" {
  description = "Budget code for tagging resource groups. Required tag for resource groups"
  type        = string
}

variable "created_by" {
  description = "Creator of this infrastructure"
  type        = string
}

variable "owner" {
  description = "Owner email for this infrastructure"
  type        = string
}

variable "project" {
  description = "Project name for tagging"
  type        = string
  default     = "DESTINY"
}

# Robots
variable "robots" {
  description = "One container app per entry. The key is the run_robot.py task the container runs."
  type = map(object({
    memory    = optional(string, "1Gi")
    replicas  = optional(number, 1)
    extra_env = optional(map(string), {})
  }))
  default = {
    match   = {}
    enhance = {}
    queue   = {}
  }
  validation {
    condition     = toset(keys(var.robots)) == toset(["match", "enhance", "queue"])
    error_message = "var.robots must have exactly the keys \"match\", \"enhance\" and \"queue\"."
  }
  validation {
    # File locks under TRANSFER_LOCKS_PATH are local to one replica.
    condition     = var.robots["queue"].replicas == 1
    error_message = "The queue robot must run exactly one replica."
  }
}

variable "extra_env" {
  description = "Environment variables applied to every robot, e.g. MATCH_INTERVAL_SECONDS or LOGLEVEL (see .config/.env.example)."
  type        = map(string)
  default     = {}
}

# DESTINY repository
variable "destiny_repository_url" {
  description = "DESTINY repository API endpoint (env: BASE_URL)"
  type        = string
}

variable "robot_id" {
  description = "Robot client ID issued at robot registration (env: ROBOT_ID)"
  type        = string
}

variable "robot_secret" {
  description = "HMAC secret for signing robot API calls (env: ROBOT_SECRET)"
  type        = string
  sensitive   = true
}

# Keycloak
variable "keycloak_id" {
  description = "Keycloak client ID (env: KEYCLOAK_ID)"
  type        = string
}

variable "keycloak_secret" {
  description = "Keycloak client secret (env: KEYCLOAK_SECRET)"
  type        = string
  sensitive   = true
}

variable "keycloak_url" {
  description = "Keycloak URL (env: KEYCLOAK_URL)"
  type        = string
  default     = "https://auth.evidence-repository.org/"
}

variable "keycloak_realm" {
  description = "Keycloak realm (env: KEYCLOAK_REALM)"
  type        = string
  default     = "destiny"
}

# Database
variable "db_name" {
  description = "Metadata cache database name (env: DB_NAME). Same default as compose.yaml."
  type        = string
  default     = "meta_cache"
}

variable "db_admin_login" {
  description = "Admin login for the PostgreSQL database (env: DB_USER)"
  type        = string
  default     = "pguser"
}

variable "db_admin_password" {
  description = "Admin password for the PostgreSQL database (env: DB_PASSWORD)"
  type        = string
  sensitive   = true
}

variable "db_crud_group_id" {
  description = "ID of the Entra ID group to assign database CRUD access; the robots' identity is added to it"
  type        = string
}

variable "db_admin_group_id" {
  description = "ID of the Entra ID group to assign database admin access"
  type        = string
}

variable "db_version" {
  description = "PostgreSQL major version; also selects the psql image of the SQL jobs"
  type        = string
  default     = "18"
}

variable "db_sku_name" {
  description = "Flexible Server SKU"
  type        = string
  default     = "B_Standard_B1ms"
}

variable "db_storage_mb" {
  description = "Flexible Server storage in MB"
  type        = number
  default     = 32768
}

variable "db_storage_tier" {
  description = "Flexible Server storage performance tier"
  type        = string
  default     = "P4"
}

# Container Registry (shared)
variable "shared_container_registry_name" {
  description = "The name of the shared container registry"
  type        = string
}

variable "shared_resource_group_name" {
  description = "The resource group containing the shared container registry"
  type        = string
}

# GitHub Actions
variable "github_repo" {
  description = "GitHub repository for Actions OIDC"
  type        = string
  default     = "destiny-evidence/bulk-abstract-ingest-robot"
}

variable "github_owner_id" {
  description = "Immutable numeric ID of the GitHub organisation."
  type        = string
}

variable "github_app_id" {
  description = "GitHub App ID for configuring repository environments"
  type        = string
}

variable "github_app_installation_id" {
  description = "GitHub App installation ID"
  type        = string
}

variable "github_app_pem" {
  description = "GitHub App private key PEM file contents"
  type        = string
  sensitive   = true
}

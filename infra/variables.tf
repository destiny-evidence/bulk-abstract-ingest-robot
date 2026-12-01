# Variables below this line are for deploying the robot
# These may not be necessary for your use case

# --- Robot identity ---

variable "app_name" {
  description = "Name used to create Azure resources and as OTEL service name. The robot's own `robot_name` setting is derived from pyproject.toml, so it does not need to be set here."
  default     = "abstract-transfer-robot"
  type        = string
}

variable "robot_id" {
  description = "The id the robot will send to destiny repository to identify itself (env: ROBOT_ID)."
  type        = string
}

variable "robot_secret" {
  description = "The secret the robot will use in HMAC auth with destiny repository (env: ROBOT_SECRET)."
  type        = string
  sensitive   = true
}

variable "destiny_repository_url" {
  description = "DESTinY repository API endpoint the robot talks to (env: BASE_URL)."
  type        = string
}

# --- Keycloak (SSO), used for reference lookups and enhancement requests ---

variable "keycloak_id" {
  description = "Keycloak client id (env: KEYCLOAK_ID)."
  type        = string
}

variable "keycloak_secret" {
  description = "Keycloak client secret (env: KEYCLOAK_SECRET)."
  type        = string
  sensitive   = true
}

variable "keycloak_url" {
  description = "Keycloak authentication url (env: KEYCLOAK_URL)."
  type        = string
  default     = "https://auth.evidence-repository.org/"
}

variable "keycloak_realm" {
  description = "Keycloak realm (env: KEYCLOAK_REALM)."
  type        = string
  default     = "destiny"
}

# --- References database (metadata cache) ---
# The database runs as a sidecar container in the container app (see main.tf),
# so the robot always connects to localhost and only credentials/names are needed.

variable "db_port" {
  description = "Port of the references database (env: DB_PORT)."
  type        = number
  default     = 5432
}

variable "db_name" {
  description = "References database name (env: DB_NAME). Defaults to the same value as compose.yaml."
  type        = string
  default     = "meta_cache"
}

variable "db_user" {
  description = "References database user (env: DB_USER)."
  type        = string
  default     = "pguser"
}

variable "db_password" {
  description = "References database password (env: DB_PASSWORD)."
  type        = string
  sensitive   = true
}

# --- Container image registry ---

variable "container_registry_name" {
  description = "Name of the container registry where robot images are pushed."
  type        = string
}

variable "container_registry_resource_group_name" {
  description = "Name of the container registry resource group."
  type        = string
}

variable "image_repository" {
  description = "Repository name inside the container registry that holds the robot image."
  type        = string
  default     = "abstract-transfer-robot"
}

variable "image_tag" {
  description = "Tag of the robot image to deploy."
  type        = string
  default     = "latest"
}

variable "environment" {
  description = "Environment for the robot, should be either development or staging (env: ENV)."
  type        = string
  default     = "staging"
}

# --- Observability ---

variable "honeycomb_endpoint" {
  description = "The Honeycomb API endpoint."
  type        = string
  default     = "https://api.honeycomb.io:443"
}

variable "honeycomb_api_key" {
  description = "The Honeycomb API key."
  type        = string
  sensitive   = true
}

# --- GitHub app auth (used by the github provider) ---

variable "github_app_id" {
  description = "The ID of the GitHub app used to authenticate the github provider."
  type        = string
}

variable "github_app_installation_id" {
  description = "The installation ID of the GitHub app used to authenticate the github provider."
  type        = string
}

variable "github_app_pem" {
  description = "The PEM file of the GitHub app used to authenticate the github provider."
  type        = string
  sensitive   = true
}

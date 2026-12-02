locals {
  # Container apps and jobs are capped at 32 characters; the managed environment allows 60.
  shortname = substr(var.environment, 0, 4)

  name            = "${var.app_name}-${var.environment}"
  robot_app_names = { for k in keys(var.robots) : k => "abstract-ingest-${k}-${local.shortname}" }
  sql_job_names   = { for k in keys(local.sql_jobs) : k => "abstract-ingest-${k}-${local.shortname}" }

  minimum_resource_tags = {
    "Created by"  = var.created_by
    "Environment" = var.environment
    "Owner"       = var.owner
    "Project"     = var.project
    "Region"      = var.region
  }

  # Replaces the compose `sql-cron` service (crond in an alpine container).
  sql_jobs = {
    tracking = {
      cron            = "* * * * *" # every minute, as in compose.yaml
      timeout_seconds = 300
      script          = "${path.module}/../scripts/tracking.sql"
    }
    compact = {
      cron            = "0 10 * * *" # daily 10:00 UTC, as in compose.yaml
      timeout_seconds = 3600
      script          = "${path.module}/../scripts/compact.sql"
    }
  }
}

variable "region" {
  description = "AWS region of the environment (ap-northeast-3 = Osaka)"
  type        = string
}

variable "profile" {
  description = "AWS CLI profile Terraform runs with"
  type        = string
}

variable "environment" {
  description = "Environment prefix: dev, demo, stg or prod. It prefixes every resource name and selects the GitHub Environment the deploy role trusts (locals.tf)."
  type        = string

  validation {
    condition     = contains(["dev", "demo", "stg", "prod"], var.environment)
    error_message = "environment must be one of dev, demo, stg, prod."
  }
}

variable "app_name" {
  description = "Application name; resources are named <environment>-<app_name>"
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,40}$", var.app_name))
    error_message = "app_name must be lowercase letters, digits and hyphens, starting with a letter."
  }
}

# ----------------------------------------
# Network
# ----------------------------------------

variable "vpc_id" {
  description = "VPC the task runs in"
  type        = string
}

variable "subnet_ids" {
  description = "Private subnets for the task (routes to the on-premise network over the S2S VPN)"
  type        = list(string)
}

variable "onprem_db_cidr" {
  description = "On-premise network holding the database, reached over the S2S VPN"
  type        = string

  validation {
    condition     = can(cidrhost(var.onprem_db_cidr, 0)) && !endswith(var.onprem_db_cidr, "/0")
    error_message = "onprem_db_cidr must be a CIDR block narrower than /0."
  }
}

variable "onprem_db_port" {
  description = "TCP port of the on-premise database (MSSQL default 1433)"
  type        = number
  default     = 1433
}

# ----------------------------------------
# GitHub Actions deploy role
# ----------------------------------------

variable "github_org" {
  description = "GitHub organisation of the application repository"
  type        = string
}

variable "github_repository" {
  description = "Application repository whose deploy job pushes the image (name only, no org). No default: a copy of this environment must name its own repository rather than inherit trust in another one."
  type        = string

  validation {
    condition     = can(regex("^[A-Za-z0-9_.-]+$", var.github_repository))
    error_message = "github_repository is the repository name only, e.g. welfan-remark."
  }
}

# ----------------------------------------
# Slack alerts
# ----------------------------------------

variable "slack_workspace_id" {
  description = "Slack workspace ID for AWS Chatbot"
  type        = string
  default     = "T03ARELF1"
}

variable "slack_alert_channel_id" {
  description = "Slack channel ID that receives the alarms"
  type        = string
  default     = "C08N2NV74LT"
}

# ----------------------------------------
# Remark AI Tool - Scheduled ECS Task
# ----------------------------------------

variable "remark_ai_tool_image" {
  description = "Image the task runs: the full 40-character commit SHA CI tagged it with, or its digest (sha256:<64 hex>). Changing it is the release (README → Release)."
  type        = string

  validation {
    condition     = can(regex("^([0-9a-f]{40}|sha256:[0-9a-f]{64})$", var.remark_ai_tool_image))
    error_message = "remark_ai_tool_image must be a full 40-character commit SHA or sha256:<64 hex> — never latest or a short SHA."
  }
}

variable "remark_ai_tool_enabled" {
  description = "Enable the schedule. Keep false until the database password is set and the image is pushed."
  type        = bool
  default     = true
}

variable "remark_ai_tool_schedule" {
  description = "Schedule expression for Remark AI Tool (rate or cron, UTC)"
  type        = string
  default     = "rate(1 hour)"
}

variable "remark_ai_tool_task_cpu" {
  description = "CPU units for Remark AI Tool task"
  type        = string
  default     = "256"
}

variable "remark_ai_tool_task_memory" {
  description = "Memory for Remark AI Tool task in MB"
  type        = string
  default     = "512"
}

variable "remark_ai_tool_environment_vars" {
  description = "Plain (non-secret) environment variables for the container. Secrets go to Secrets Manager and container_secrets, never here."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for k in keys(var.remark_ai_tool_environment_vars) : length(regexall("(?i)(password|secret|token|api_?key)", k)) == 0])
    error_message = "A key that looks like a secret (PASSWORD, SECRET, TOKEN, API_KEY) belongs in Secrets Manager, not in remark_ai_tool_environment_vars."
  }
}

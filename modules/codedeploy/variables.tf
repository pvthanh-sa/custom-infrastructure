variable "aws_region" {}
variable "app_name" {}
variable "ecs_cluster_name" {}
variable "ecs_service_name" {}
variable "lb_listener_prod_arn" {}
variable "lb_listener_test_arn" {}
variable "lb_target_group_blue_name" {}
variable "lb_target_group_green_name" {}
variable "task_definition_arn" {
  type        = string
  description = "The ARN of the task definition including revision number"
}
variable "container_name" {
  type        = string
  description = "The name of the container"
}
variable "container_port" {
  type        = number
  description = "The port number on the container"
}
variable "deployment_config_name" {
  type        = string
  description = "The name of the deployment configuration"
  default     = "CodeDeployDefault.ECSAllAtOnce"
}
variable "revision_appspec_key" {
  type        = string
  description = "The key of the AppSpec file in the revision"
  default     = "appspec.yaml"
}
variable "revision_bundle_type" {
  type        = string
  description = "The type of the revision bundle"
  default     = "yaml"
}

variable "appspec_retention_days" {
  type        = number
  description = "Days after which CURRENT AppSpec objects expire. null (default) = never: the bucket holds the live AppSpec keys (appspec.yaml and the rotation key the app pipeline publishes, a few KB each), and expiring them leaves a secret rotation or a rollback with nothing to deploy once a service goes that long without a release. Set a number only if something writes one file per deployment here."
  default     = null

  validation {
    condition     = var.appspec_retention_days == null || try(var.appspec_retention_days >= 1, false)
    error_message = "appspec_retention_days must be null (never expire) or at least 1."
  }
}

variable "alarm_names" {
  type        = list(string)
  description = "CloudWatch alarm names watched during every deployment (at most 10). Any of them in ALARM stops the deployment and rolls it back (DEPLOYMENT_STOP_ON_ALARM) — typically this service's target-group 5xx and unhealthy-host alarms. Empty (default) = roll back on deployment failure only. Alarms are watched until the original task set is terminated, so pair this with termination_wait_time_in_minutes."
  default     = []

  validation {
    condition     = length(var.alarm_names) <= 10
    error_message = "CodeDeploy watches at most 10 alarms per deployment group."
  }
}

variable "ignore_alarm_poll_failure" {
  type        = bool
  description = "Continue a deployment when CodeDeploy cannot read the alarms' state. false (default) stops it: an alarm nobody can read protects nothing."
  default     = false
}

variable "termination_wait_time_in_minutes" {
  type        = number
  description = "Minutes the original (blue) task set keeps running after production traffic moves to the new one. Inside this window a rollback is instant (an alarm, or stop-deployment) and alarms are still watched; after it, a rollback is a new deployment. 1 (default) keeps the double-capacity cost lowest; 10–15 is the usual choice for production with alarm_names."
  default     = 1

  validation {
    condition     = var.termination_wait_time_in_minutes >= 0 && var.termination_wait_time_in_minutes <= 2880
    error_message = "termination_wait_time_in_minutes must be between 0 and 2880 (CodeDeploy's limit)."
  }
}

variable "appspec_noncurrent_retention_days" {
  type        = number
  description = "Number of days to retain noncurrent versions of appspec files"
  default     = 7
}

variable "tags" {
  type        = map(string)
  description = "Tags to apply to resources"
  default     = {}
}

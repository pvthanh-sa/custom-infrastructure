# Remark AI Tool Outputs

output "remark_ai_tool_ecr_repository_url" {
  description = "URL of the ECR repository CI pushes to"
  value       = module.remark_ai_tool_ecr.repository_url
}

output "remark_ai_tool_image_uri" {
  description = "Image the task definition runs"
  value       = local.image_uri
}

output "remark_ai_tool_db_password_secret_arn" {
  description = "ARN of the Secrets Manager secret holding the database password (value set out-of-band)"
  value       = aws_secretsmanager_secret.ecs_db_password.arn
}

output "remark_ai_tool_db_password_secret_name" {
  description = "Name of the Secrets Manager secret holding the database password"
  value       = aws_secretsmanager_secret.ecs_db_password.name
}

output "remark_ai_tool_vpc_endpoint_sg_id" {
  description = "Security group of the task — add it to allowed_security_group_ids_for_vpc_endpoints"
  value       = aws_security_group.remark_ai_tool_vpc_endpoint.id
}

output "remark_ai_tool_cluster_name" {
  description = "ECS cluster the schedule runs the task in"
  value       = module.remark_ai_tool_ecs.cluster_name
}

output "remark_ai_tool_log_group_name" {
  description = "CloudWatch log group of the task"
  value       = module.remark_ai_tool_ecs.log_group_name
}

output "remark_ai_tool_rule_name" {
  description = "EventBridge rule that starts the task"
  value       = module.remark_ai_tool_scheduler.rule_name
}

output "github_deploy_role_name" {
  description = "IAM role the deploy job assumes — the AWS_DEPLOY_ROLE_NAME variable of its GitHub Environment"
  value       = module.aws_oidc_with_github_actions.iam_role_name
}

output "github_deploy_subject_claim" {
  description = "The only OIDC sub claim the deploy role trusts — the job must run with this GitHub Environment"
  value       = "repo:${var.github_org}/${var.github_repository}:environment:${local.github_environment}"
}

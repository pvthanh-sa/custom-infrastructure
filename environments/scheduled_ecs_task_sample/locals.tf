locals {
  app_name   = "${var.environment}-${var.app_name}"
  account_id = data.aws_caller_identity.user.account_id

  # GitHub Environment the application's deploy job runs in for each Terraform environment
  # (rules/cicd.md: develop / demo / staging / production). The deploy role trusts only that one.
  github_environment = {
    dev  = "develop"
    demo = "demo"
    stg  = "staging"
    prod = "production"
  }[var.environment]

  image_uri = (
    startswith(var.remark_ai_tool_image, "sha256:")
    ? "${module.remark_ai_tool_ecr.repository_url}@${var.remark_ai_tool_image}"
    : "${module.remark_ai_tool_ecr.repository_url}:${var.remark_ai_tool_image}"
  )

  tags = {
    Project     = "welfan-remark-ai-tool"
    Environment = var.environment
    ManagedBy   = "Terraform"
  }
}

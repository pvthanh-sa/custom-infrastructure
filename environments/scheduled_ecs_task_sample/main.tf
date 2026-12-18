# ========================================
# Remark AI Tool - Scheduled ECS Task
# ========================================

# ----------------------------------------
# Database password — Secrets Manager
# ----------------------------------------
# Terraform creates the container only. The value is set out-of-band (README → First apply), so
# the password never passes through a tfvars file, a plan or the state.

resource "random_uuid" "ecs_secrets_uuid" {}

resource "aws_secretsmanager_secret" "ecs_db_password" {
  # The suffix lets a re-created environment reuse the name while the old secret is still in its
  # recovery window.
  name        = "${local.app_name}-db-password-${substr(random_uuid.ecs_secrets_uuid.result, 0, 8)}"
  description = "Database password for ${local.app_name} ECS task (value set out-of-band)"

  tags = merge(local.tags, {
    Name = "${local.app_name}-db-password"
  })
}

# ----------------------------------------
# IAM — what the task may do
# ----------------------------------------

# Execution role: ECS reads the password at task start. The secret uses the AWS-managed key
# aws/secretsmanager, whose key policy already lets Secrets Manager decrypt for principals of this
# account — a customer-managed key would add kms:Decrypt on that key here.
data "aws_iam_policy_document" "ecs_task_secrets_access" {
  statement {
    sid       = "ReadDbPassword"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.ecs_db_password.arn]
  }
}

resource "aws_iam_policy" "ecs_task_secrets_access" {
  name        = "${local.app_name}-secrets-access"
  description = "Allow ECS to read the ${local.app_name} database password at task start"
  policy      = data.aws_iam_policy_document.ecs_task_secrets_access.json

  tags = local.tags
}

# Task role: the application calls Bedrock (Anthropic Claude models). Cross-region inference
# profiles route a request to the foundation model in any region of the profile, so the model ARN
# keeps the region wildcard.
data "aws_iam_policy_document" "ecs_task_bedrock_access" {
  statement {
    sid       = "BedrockModelAccess"
    actions   = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = ["arn:aws:bedrock:*::foundation-model/anthropic.claude-*"]
  }

  statement {
    sid     = "BedrockInferenceProfileAccess"
    actions = ["bedrock:InvokeModel", "bedrock:InvokeModelWithResponseStream"]
    resources = [
      "arn:aws:bedrock:*::inference-profile/global.anthropic.claude-*",
      "arn:aws:bedrock:*:${local.account_id}:inference-profile/*",
    ]
  }
}

resource "aws_iam_policy" "ecs_task_bedrock_access" {
  name        = "${local.app_name}-bedrock-access"
  description = "Allow the ${local.app_name} task to invoke Bedrock models and inference profiles"
  policy      = data.aws_iam_policy_document.ecs_task_bedrock_access.json

  tags = local.tags
}

# ----------------------------------------
# ECR
# ----------------------------------------

module "remark_ai_tool_ecr" {
  source = "../../modules/ecr_private_registry"

  repository_name = local.app_name
  # A tag can never be re-pointed, so the commit SHA the task runs names exactly one image.
  image_tag_mutability = "IMMUTABLE"
  tags                 = local.tags
}

# ----------------------------------------
# Network
# ----------------------------------------

resource "aws_security_group" "remark_ai_tool_vpc_endpoint" {
  name        = "${local.app_name}-ecs-task-sg"
  description = "Security group for ${local.app_name} ECS task to access VPC endpoints and on-premise database"
  vpc_id      = var.vpc_id

  # ECR, Secrets Manager, CloudWatch Logs and Bedrock over HTTPS
  egress {
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
    description = "Allow HTTPS to AWS APIs"
  }

  egress {
    from_port   = var.onprem_db_port
    to_port     = var.onprem_db_port
    protocol    = "tcp"
    cidr_blocks = [var.onprem_db_cidr]
    description = "Allow MSSQL traffic to on-premise database via VPN"
  }

  tags = merge(local.tags, {
    Name = "${local.app_name}-ecs-task-sg"
  })
}

# ----------------------------------------
# Scheduled task
# ----------------------------------------

module "remark_ai_tool_ecs" {
  source = "../../modules/ecs_scheduled_task"

  app_name     = local.app_name
  cluster_name = local.app_name

  # Container — the image CI built, scanned and pushed for one commit
  ecr_image_uri  = local.image_uri
  container_name = "${local.app_name}-container"
  task_cpu       = var.remark_ai_tool_task_cpu
  task_memory    = var.remark_ai_tool_task_memory

  # Plain settings; the password arrives through container_secrets
  container_environment = [
    for key, value in var.remark_ai_tool_environment_vars : {
      name  = key
      value = value
    }
  ]

  container_secrets = [
    {
      name      = "DATABASE_PASSWORD"
      valueFrom = aws_secretsmanager_secret.ecs_db_password.arn
    }
  ]

  log_retention_days = 30

  task_execution_role_policy_arns = [aws_iam_policy.ecs_task_secrets_access.arn]
  task_role_policy_arns           = [aws_iam_policy.ecs_task_bedrock_access.arn]

  tags = local.tags
}

module "remark_ai_tool_scheduler" {
  source = "../../modules/scheduled_task_eventbridge"

  app_name            = local.app_name
  schedule_expression = var.remark_ai_tool_schedule
  rule_description    = "Run ${local.app_name} on ${var.remark_ai_tool_schedule}"
  enable_rule         = var.remark_ai_tool_enabled

  target_type             = "ecs"
  ecs_cluster_arn         = module.remark_ai_tool_ecs.cluster_arn
  ecs_task_definition_arn = module.remark_ai_tool_ecs.task_definition_arn
  ecs_pass_role_arns = [
    module.remark_ai_tool_ecs.task_role_arn,
    module.remark_ai_tool_ecs.task_execution_role_arn,
  ]
  ecs_task_count         = 1
  ecs_subnet_ids         = var.subnet_ids
  ecs_security_group_ids = [aws_security_group.remark_ai_tool_vpc_endpoint.id]
  ecs_assign_public_ip   = false # private subnets; the database is reached over the S2S VPN
  ecs_launch_type        = "FARGATE"

  tags = local.tags
}

# ----------------------------------------
# GitHub Actions deploy role
# ----------------------------------------
# Trusted by exactly one claim: the deploy job of the application repository running in this
# environment's GitHub Environment (local.github_environment). It can push to this repository and
# nothing else — the release itself is a reviewed change to remark_ai_tool_image (README → Release).

module "aws_oidc_with_github_actions" {
  source = "../../modules/aws_oidc_with_github_actions"

  create_oidc_provider = false # the account's GitHub provider already exists
  app_name             = local.app_name
  github_org           = var.github_org
  github_repositories  = [var.github_repository]
  subject_claims       = ["repo:${var.github_org}/${var.github_repository}:environment:${local.github_environment}"]

  tags = local.tags
}

data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"] # this action has no resource-level permissions
  }

  statement {
    sid = "EcrPushPull"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
      "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload",
      "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [module.remark_ai_tool_ecr.repository_arn]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "${local.app_name}-github-deploy"
  role   = module.aws_oidc_with_github_actions.iam_role_name
  policy = data.aws_iam_policy_document.github_deploy.json
}

# ----------------------------------------
# Alerts
# ----------------------------------------

module "chatbot_slack_alert" {
  source = "../../modules/chatbot_slack"

  app_name           = local.app_name
  slack_workspace_id = var.slack_workspace_id
  slack_channel_id   = var.slack_alert_channel_id
  slack_channel_name = "system-alert"
  tags               = local.tags

  providers = {
    aws   = aws
    awscc = awscc
  }
}

module "remark_ai_tool_ecs_alarms" {
  source = "../../modules/cloudwatch_alarm_ecs_scheduled_task"

  app_name                    = local.app_name
  cluster_name                = module.remark_ai_tool_ecs.cluster_name
  log_group_name              = module.remark_ai_tool_ecs.log_group_name
  chatbot_alert_sns_topic_arn = module.chatbot_slack_alert.chatbot_sns_topic_arn

  # A run that logs an error — the task itself exits 0 either way
  enable_task_failure_monitoring = true
  task_failure_log_pattern       = "?ERROR ?CRITICAL ?Exception ?Traceback ?\"❌\""

  cpu_high_threshold    = 80
  memory_high_threshold = 80

  enable_log_error_monitoring = true
  log_error_pattern           = "?ERROR ?CRITICAL ?Exception ?Traceback ?\"❌\""

  tags = local.tags
}

module "remark_ai_tool_eventbridge_alarms" {
  source = "../../modules/cloudwatch_alarm_eventbridge"

  app_name                    = local.app_name
  rule_name                   = module.remark_ai_tool_scheduler.rule_name
  chatbot_alert_sns_topic_arn = module.chatbot_slack_alert.chatbot_sns_topic_arn

  # Heartbeat: alarm when the rule has not fired for two hours — twice the default schedule. Keep
  # it at least twice remark_ai_tool_schedule. Off while the rule is disabled, which never fires.
  enable_invocations_monitoring = var.remark_ai_tool_enabled
  invocations_low_period        = 7200
  invocations_low_threshold     = 1

  enable_dlq_monitoring = false # the target has no dead-letter queue

  tags = local.tags
}

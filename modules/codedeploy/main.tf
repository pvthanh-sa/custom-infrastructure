module "codedeploy_api_role" {
  source     = "../iam_role"
  name       = "${var.app_name}-codedeploy-role"
  identifier = "codedeploy.amazonaws.com"
  policy_arns_map = {
    "policy_1" = data.aws_iam_policy.codedeploy_role_policy.arn
  }

  tags = merge(
    var.tags,
    {
      Name = "${var.app_name}-codedeploy-role"
    }
  )
}

resource "aws_codedeploy_app" "this" {
  compute_platform = "ECS"
  name             = var.app_name

  tags = merge(
    var.tags,
    {
      Name = "${var.app_name}"
    }
  )
}

resource "aws_codedeploy_deployment_group" "this" {
  app_name               = aws_codedeploy_app.this.name
  deployment_config_name = var.deployment_config_name
  deployment_group_name  = "${var.app_name}-dg"
  service_role_arn       = module.codedeploy_api_role.iam_role_arn

  auto_rollback_configuration {
    enabled = true
    events  = length(var.alarm_names) > 0 ? ["DEPLOYMENT_FAILURE", "DEPLOYMENT_STOP_ON_ALARM"] : ["DEPLOYMENT_FAILURE"]
  }

  dynamic "alarm_configuration" {
    for_each = length(var.alarm_names) > 0 ? [1] : []
    content {
      enabled                   = true
      alarms                    = var.alarm_names
      ignore_poll_alarm_failure = var.ignore_alarm_poll_failure
    }
  }

  blue_green_deployment_config {
    deployment_ready_option {
      action_on_timeout = "CONTINUE_DEPLOYMENT"
    }

    terminate_blue_instances_on_deployment_success {
      action                           = "TERMINATE"
      termination_wait_time_in_minutes = var.termination_wait_time_in_minutes
    }
  }

  deployment_style {
    deployment_option = "WITH_TRAFFIC_CONTROL"
    deployment_type   = "BLUE_GREEN"
  }

  ecs_service {
    cluster_name = var.ecs_cluster_name
    service_name = var.ecs_service_name
  }

  load_balancer_info {
    target_group_pair_info {
      prod_traffic_route {
        listener_arns = [
          var.lb_listener_prod_arn
        ]
      }

      test_traffic_route {
        listener_arns = [
          var.lb_listener_test_arn
        ]
      }

      target_group {
        name = var.lb_target_group_blue_name
      }

      target_group {
        name = var.lb_target_group_green_name
      }
    }
  }

  tags = merge(
    var.tags,
    {
      Name = "${var.app_name}-dg"
    }
  )
}

resource "random_uuid" "s3_bucket_postfix_uuid" {}

resource "aws_s3_bucket" "codedeploy_revisions" {
  bucket = "${var.app_name}-codedeploy-revisions-${substr(random_uuid.s3_bucket_postfix_uuid.result, 0, 3)}"

  tags = merge(
    var.tags,
    {
      Name = "${var.app_name}-codedeploy-revisions-${substr(random_uuid.s3_bucket_postfix_uuid.result, 0, 3)}"
    }
  )
}

resource "aws_s3_bucket_versioning" "codedeploy_revisions" {
  bucket = aws_s3_bucket.codedeploy_revisions.id
  versioning_configuration {
    status = "Enabled"
  }
}

# Private artifacts bucket — block every public-access path.
resource "aws_s3_bucket_public_access_block" "codedeploy_revisions" {
  bucket = aws_s3_bucket.codedeploy_revisions.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "codedeploy_revisions" {
  bucket = aws_s3_bucket.codedeploy_revisions.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# S3 Lifecycle Policy - Cleanup old appspec files
# Appspec files are small (~2-5KB), so STANDARD_IA would cost MORE due to 128KB minimum charge
resource "aws_s3_bucket_lifecycle_configuration" "codedeploy_revisions" {
  bucket = aws_s3_bucket.codedeploy_revisions.id

  rule {
    id     = "cleanup-old-appspecs"
    status = "Enabled"

    # Apply to all objects in the bucket
    filter {}

    # Current objects expire only when appspec_retention_days is set: the bucket holds the live
    # AppSpec keys, and expiring them leaves a rotation or a rollback with nothing to deploy.
    dynamic "expiration" {
      for_each = var.appspec_retention_days == null ? [] : [var.appspec_retention_days]
      content {
        days = expiration.value
      }
    }

    # Clean up old versions quickly (if versioning enabled)
    noncurrent_version_expiration {
      noncurrent_days = var.appspec_noncurrent_retention_days
    }
  }

  depends_on = [aws_s3_bucket_versioning.codedeploy_revisions]
}

resource "aws_s3_bucket_policy" "codedeploy_revisions_policy" {
  bucket = aws_s3_bucket.codedeploy_revisions.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "codedeploy.amazonaws.com"
        }
        Action   = "s3:GetObject"
        Resource = "${aws_s3_bucket.codedeploy_revisions.arn}/*"
      }
    ]
  })
}

resource "aws_s3_object" "revision_appspec" {
  bucket = aws_s3_bucket.codedeploy_revisions.bucket
  key    = var.revision_appspec_key
  content = templatefile("${path.module}/appspec.yaml.tpl", {
    task_definition_arn = var.task_definition_arn
    container_name      = var.container_name
    container_port      = var.container_port
  })

  tags = merge(
    var.tags,
    {
      Name = "${var.app_name}-appspec"
    }
  )
}

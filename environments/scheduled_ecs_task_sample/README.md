# Scheduled ECS task — reference environment

Terraform for **Remark AI Tool** (`liongarden/welfan-remark`), a batch job that EventBridge starts on
a schedule as a Fargate task. It reads an on-premise MSSQL database over the site-to-site VPN and
calls Bedrock. The values are those of Osaka production (`environment = "prod"`,
`ap-northeast-3`, state key `osaka-prod/terraform.tfstate`); copy the directory to start another
scheduled job and replace them.

## What it creates

| Resource | Name (prod) |
| -------- | ----------- |
| ECR repository (IMMUTABLE tags, scan on push) | `prod-remark-ai-tool` |
| ECS cluster + Fargate task definition (256 CPU / 512 MB) | `prod-remark-ai-tool` |
| CloudWatch log group (30 days) | `/ecs/prod-remark-ai-tool` |
| EventBridge rule (default `rate(1 hour)`) + its role | `prod-remark-ai-tool-scheduled-rule` |
| Secrets Manager secret — DB password, value set out-of-band | `prod-remark-ai-tool-db-password-<8 hex>` |
| Security group: 443 out, 1433 to the on-premise network | `prod-remark-ai-tool-ecs-task-sg` |
| GitHub deploy role (ECR push to this repository only) | `prod-remark-ai-tool-github-oidc-role` |
| AWS Chatbot → Slack `#system-alert`, task and schedule alarms | — |

Modules: `ecr_private_registry`, `ecs_scheduled_task`, `scheduled_task_eventbridge`,
`aws_oidc_with_github_actions`, `chatbot_slack`, `cloudwatch_alarm_ecs_scheduled_task`,
`cloudwatch_alarm_eventbridge` — all under `../../modules/`.

## The deploy role trusts one claim

| `environment` | GitHub Environment | Trusted `sub` |
| ------------- | ------------------ | ------------- |
| `dev` | `develop` | `repo:<org>/<repo>:environment:develop` |
| `demo` | `demo` | `repo:<org>/<repo>:environment:demo` |
| `stg` | `staging` | `repo:<org>/<repo>:environment:staging` |
| `prod` | `production` | `repo:liongarden/welfan-remark:environment:production` |

The deploy job must declare that environment (`environment: production`); a job without it — or a
run from another branch, a pull request or a tag outside the environment's deployment-branch
policy — cannot assume the role. `terraform output github_deploy_subject_claim` prints the claim.

## First apply

```bash
cp terraform.tfvars.example terraform.tfvars   # then fill vpc_id, subnet_ids, DATABASE_* …
# backend-osaka-prod.hcl (gitignored): bucket = "<state bucket>", region = "ap-northeast-3", profile = "<profile>"
terraform init -backend-config=backend-osaka-prod.hcl
terraform plan -out=tfplan                     # review, then:
terraform apply tfplan
```

Keep `remark_ai_tool_enabled = false` for this apply. Then:

1. **Set the password** — it never passes through Terraform:

   ```bash
   SECRET_ARN=$(terraform output -raw remark_ai_tool_db_password_secret_arn)
   read -rsp 'DB password: ' DB_PASSWORD; echo
   printf '%s' "$DB_PASSWORD" | aws secretsmanager put-secret-value --secret-id "$SECRET_ARN" \
     --secret-string file:///dev/stdin --profile <profile>   # stdin: never in argv or history
   unset DB_PASSWORD
   ```

2. **Push the first image** from the application repository's deploy job (or by hand, tagged with
   the full commit SHA), and set `remark_ai_tool_image` to that SHA.
3. Set `remark_ai_tool_enabled = true`, plan, apply.

A task started before step 1 fails at start with a missing secret value — that is the intended
failure, not a permissions problem.

## Release

Terraform owns the task definition, so the image the schedule runs is `remark_ai_tool_image`:

1. CI builds the image, scans it, and pushes `:<full commit SHA>` — the repository is IMMUTABLE, so
   that tag names those bytes forever. The deploy role can do this and nothing more.
2. Set `remark_ai_tool_image` to the SHA (or to the `sha256:` digest CI reported), plan, apply. The
   plan shows a new task-definition revision and the rule's target moving to it.
3. Rollback: set the previous SHA and apply again.

`latest` and short SHAs are rejected by validation: a schedule that runs "whatever was pushed last"
runs an image no one reviewed. Releasing through Terraform suits a job that changes occasionally;
a job released several times a day should have CI register the revision and update the rule's
target instead (`ecs:RegisterTaskDefinition`, `events:PutTargets`, `iam:PassRole` on the task and
EventBridge roles, and `ignore_changes` on the target here) — a separate design, not a tweak.

## Configuration

| Variable | Default | Notes |
| -------- | ------- | ----- |
| `remark_ai_tool_schedule` | `rate(1 hour)` | `rate(30 minutes)`, `cron(0 9 * * ? *)` (UTC). Keep the heartbeat alarm's 2-hour window at least twice the interval |
| `remark_ai_tool_task_cpu` / `_memory` | `256` / `512` | a valid Fargate pair |
| `remark_ai_tool_environment_vars` | `{}` | plain settings only — a key containing PASSWORD, SECRET, TOKEN or API_KEY is rejected |
| `onprem_db_cidr` / `onprem_db_port` | — / `1433` | the only non-HTTPS egress |
| `remark_ai_tool_enabled` | `true` | `false` disables the rule and its heartbeat alarm |

## Operations

```bash
CLUSTER=$(terraform output -raw remark_ai_tool_cluster_name)
aws logs tail "$(terraform output -raw remark_ai_tool_log_group_name)" --follow
aws ecs list-tasks --cluster "$CLUSTER" --desired-status STOPPED
aws ecs describe-tasks --cluster "$CLUSTER" --tasks <task-id> --query 'tasks[0].stoppedReason'
aws events describe-rule --name "$(terraform output -raw remark_ai_tool_rule_name)"
```

A successful run logs `✅ Database connected successfully!`, `✅ Query executed successfully!` and
`✅ Connection Test Completed Successfully`. A run that logs `ERROR`, `CRITICAL`, `Exception`,
`Traceback` or `❌` raises an alarm in `#system-alert`, as does a rule that has not fired for two
hours.

## Security

- Private subnets, no public IP; the database is reached only over the VPN, on its port.
- The password lives in Secrets Manager; the execution role may read that one secret.
- The task role may invoke Anthropic models on Bedrock and nothing else.
- EventBridge may run this task definition, in this cluster, passing only its two roles.

## Cost

Fargate bills only the minutes a run executes (0.25 vCPU / 0.5 GB), so the bill follows run length
times frequency — a few-minute run every hour is a few dollars a month. CloudWatch Logs and ECR
storage add $1–3. Price a different schedule with the AWS Pricing Calculator for ap-northeast-3.

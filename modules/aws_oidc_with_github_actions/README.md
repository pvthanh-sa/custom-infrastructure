# AWS OIDC with GitHub Actions Terraform Module

Terraform module which creates OIDC provider and IAM role for GitHub Actions on AWS.

## Features

This module supports creating:

- **OIDC Provider** - GitHub Actions OIDC identity provider (optional; one per account)
- **IAM Role** - Role assumable only by the exact workflow runs listed in `subject_claims`
- **Built-in policy (lab only)** - ECR/ECS/CodeDeploy/S3/CloudFront on `Resource "*"`, off by default

The trust is **fail-closed**: `subject_claims` is required, matched with `StringEquals`, and rejects
`*` and `?`. A claim of `repo:<org>/<repo>:*` would let any branch, pull request or tag of the repo
assume the role, so there is no way to ask for it. The role carries **no permissions** unless the
caller attaches them — attach a policy scoped to this app's resources to `iam_role_name`.

## Usage

### Example 1: Deploy role for one environment (existing OIDC provider)

The deploy job runs with `environment: production`, so its token's `sub` is
`repo:<org>/<repo>:environment:production`. A run from any other branch, PR or environment is refused.

```terraform
module "github_deploy_role" {
  source = "../../modules/aws_oidc_with_github_actions"

  create_oidc_provider = false # the account's provider already exists
  app_name             = local.app_name
  github_org           = "your-organization"
  github_repositories  = ["your-app-server"]
  subject_claims       = ["repo:your-organization/your-app-server:environment:production"]

  tags = local.tags
}

# Least privilege for the deploy target — here: push to this app's repository only.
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
    resources = [module.ecr.repository_arn]
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "${local.app_name}-github-deploy"
  role   = module.github_deploy_role.iam_role_name
  policy = data.aws_iam_policy_document.github_deploy.json
}
```

The full per-target policies (ECS service with CodeDeploy, GitOps, static site) are in the
guideline kit's `knowledge/templates/app-cicd/README.md` → *IAM — least privilege per target*.

### Example 2: First environment in an account (creates the OIDC provider)

```terraform
module "github_deploy_role" {
  source = "../../modules/aws_oidc_with_github_actions"

  create_oidc_provider = true # only once per account; every other caller sets false
  app_name             = "dev-myapp"
  github_org           = "your-organization"
  github_repositories  = ["myapp-backend"]
  subject_claims       = ["repo:your-organization/myapp-backend:environment:develop"]
}
```

### Example 3: One role trusted by several repositories

```terraform
module "github_deploy_role" {
  source = "../../modules/aws_oidc_with_github_actions"

  create_oidc_provider = false
  app_name             = "stg-myapp"
  github_org           = "your-organization"
  github_repositories  = ["myapp-server", "myapp-client"]
  subject_claims = [
    "repo:your-organization/myapp-server:environment:staging",
    "repo:your-organization/myapp-client:environment:staging",
  ]
}
```

Prefer one role per repository when the repositories deploy different resources: a shared role holds
the union of their permissions.

### Choosing the claim

| The job that assumes the role… | `sub` claim |
| ------------------------------ | ----------- |
| sets `environment: <name>` | `repo:<org>/<repo>:environment:<name>` |
| has no environment, runs on a branch | `repo:<org>/<repo>:ref:refs/heads/<branch>` |
| has no environment, runs on a tag | `repo:<org>/<repo>:ref:refs/tags/<tag>` (exact tag — use an environment for releases) |
| runs on a pull request | `repo:<org>/<repo>:pull_request` — never for a deploy role |

Use an environment for anything that deploys: its deployment-branch policy decides which refs may
use it, and the claim stays the same across releases. A repository with a customised OIDC subject
template issues a different `sub` format; this module expects the default one.

**`repo:<org>/<repo>` has two forms, and the trust must use the one the repository issues.** A
repository created, renamed or transferred after 2026-07-15 (github.com) puts the numeric IDs in the
subject: `repo:<org>@<org-id>/<repo>@<repo-id>:environment:<name>`. An older repository keeps
`repo:<org>/<repo>:…` until it opts in, is renamed or is transferred — any of these changes its `sub`,
and a trust on the old string stops matching. Read the prefix, then append `:<context>`:

```sh
gh api repos/<org>/<repo>/actions/oidc/customization/sub --jq .sub_claim_prefix
# repo:your-organization@123456/your-app-server@456789
```

`github_org` and `github_repositories` stay plain names in both cases. To move a live repository
without a failed deploy, list both forms in `subject_claims`, switch, then drop the old one.

## GitHub Actions Workflow Configuration

```yaml
permissions: {}

jobs:
  deploy:
    runs-on: ubuntu-latest
    environment: production # the sub claim the role trusts
    permissions:
      id-token: write
      contents: read
    steps:
      - name: Configure AWS Credentials
        uses: aws-actions/configure-aws-credentials@v4 # pin by commit SHA in production repos
        with:
          role-to-assume: arn:aws:iam::${{ secrets.AWS_ACCOUNT_ID }}:role/prod-myapp-github-oidc-role
          aws-region: ${{ vars.AWS_REGION }}
```

## Generate the Thumbprint

To generate the thumbprint, you can use the following OpenSSL command to get the SHA-1 thumbprint of the OIDC provider's certificate:

```sh
echo | openssl s_client -servername token.actions.githubusercontent.com -showcerts -connect token.actions.githubusercontent.com:443 2>/dev/null | openssl x509 -fingerprint -noout | sed 's/://g' | awk -F= '{print tolower($2)}'
```

This command will output the SHA-1 thumbprint of the certificate.

## Built-in policy (`attach_default_permissions_policy = true`)

Lab use only. It grants, on `Resource "*"`: ECR push/pull, ECS RegisterTaskDefinition/UpdateService/
RunTask, CodeDeploy deployments, S3 Get/Put/Delete/List and CloudFront invalidations — every repository,
service and bucket in the account — plus `iam:PassRole` on `passrole_target_role_arns` to
`ecs-tasks.amazonaws.com`.

## Inputs

| Name                              | Description                                                        | Type           | Default                    | Required |
| --------------------------------- | ------------------------------------------------------------------ | -------------- | -------------------------- | :------: |
| app_name                          | Application name for resource naming                               | `string`       | n/a                        |   yes    |
| github_org                        | GitHub organization name                                           | `string`       | n/a                        |   yes    |
| github_repositories               | Repositories the claims may name                                   | `list(string)` | n/a                        |   yes    |
| subject_claims                    | Exact `sub` claims allowed to assume the role (no `*`/`?`)         | `list(string)` | n/a                        |   yes    |
| attach_default_permissions_policy | Attach the built-in `Resource "*"` policy (lab only)               | `bool`         | `false`                    |    no    |
| passrole_target_role_arns         | Roles the built-in policy may pass (read only when it is attached) | `list(string)` | `[]`                       |    no    |
| create_oidc_provider              | Whether to create the OIDC provider                                | `bool`         | `true`                     |    no    |
| oidc_url                          | URL of the OIDC identity provider                                  | `string`       | `https://token.actions...` |    no    |
| client_id_list                    | List of client IDs (audiences)                                     | `list(string)` | `["sts.amazonaws.com"]`    |    no    |
| thumbprint_list                   | Server certificate thumbprints                                     | `list(string)` | Default GitHub thumbprints |    no    |
| iam_role_name                     | Suffix of the role name (`<app_name>-<iam_role_name>`)             | `string`       | `"github-oidc-role"`       |    no    |
| iam_role_description              | Description of the IAM role                                        | `string`       | `"IAM role to enable..."`  |    no    |
| iam_role_path                     | Path of the IAM role                                               | `string`       | `"/"`                      |    no    |
| max_session_duration              | Maximum session duration in seconds                                | `number`       | `3600`                     |    no    |
| tags                              | Tags to apply to resources                                         | `map(string)`  | `{}`                       |    no    |

## Outputs

| Name              | Description                                                               |
| ----------------- | ------------------------------------------------------------------------- |
| oidc_provider_arn | ARN of the OIDC provider                                                  |
| iam_role_arn      | ARN of the GitHub Actions IAM role                                        |
| iam_role_name     | Name of the GitHub Actions IAM role — attach the caller's policy here     |
| iam_policy_arn    | ARN of the built-in policy (null when it is not attached)                 |

## Important Notes

1. **OIDC Provider is Account-Wide**: Only create one OIDC provider per AWS account. Set `create_oidc_provider = false` for additional environments.

2. **Thumbprint Updates**: GitHub occasionally updates their certificate thumbprint. Keep `thumbprint_list` updated.

3. **Trust is exact**: a claim must match the token's `sub` character for character, including the
   case of the organisation and repository names. A job that cannot assume the role usually runs
   without the `environment:` its claim names, or its repository issues the other subject form
   (*Choosing the claim*).

## Tests

`tests/trust.tftest.hcl` proves the fail-closed trust (exact claims with `StringEquals`; wildcard,
empty, malformed, unlisted-repo and other-org claims rejected, in both subject forms; no policy unless
asked). It runs
offline with mock providers — no AWS credentials:

```sh
terraform init -backend=false && terraform test
```

## Requirements

| Name      | Version  |
| --------- | -------- |
| terraform | >= 1.4.0 |
| aws       | >= 5.86.1 |

## License

Apache 2 Licensed. See LICENSE for full details.

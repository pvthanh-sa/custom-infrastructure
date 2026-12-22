variable "app_name" {
  description = "The name of the application"
  type        = string
}

variable "oidc_url" {
  description = "The URL of the identity provider. Corresponds to the iss claim."
  type        = string
  default     = "https://token.actions.githubusercontent.com"
}

variable "create_oidc_provider" {
  description = "Whether to create the OIDC provider (set to false if it already exists)"
  type        = bool
  default     = true
}

variable "client_id_list" {
  description = "A list of client IDs (also known as audiences)."
  type        = list(string)
  default     = ["sts.amazonaws.com"]
}

variable "thumbprint_list" {
  description = "A list of server certificate thumbprints for the OpenID Connect (OIDC) identity provider's server certificate(s)."
  type        = list(string)
  default     = ["6938fd4d98bab03faadb97b34396831e3780aea1", "1c58a3a8518e8759bf075b76b750d4f2df264fcd"]
}

variable "github_org" {
  description = "GitHub organisation name."
  type        = string
}

variable "github_repositories" {
  description = "List of GitHub repository names."
  type        = list(string)
}

variable "subject_claims" {
  description = <<-EOT
    Exact GitHub OIDC `sub` claims allowed to assume the role — one per deploy context, e.g.
    "repo:<org>/<repo>:environment:production" (a job with `environment: production`) or
    "repo:<org>/<repo>:ref:refs/heads/main". A repository created, renamed or transferred after
    2026-07-15 issues "repo:<org>@<org-id>/<repo>@<repo-id>:<context>" instead; read the prefix a
    repository uses with
    `gh api repos/<org>/<repo>/actions/oidc/customization/sub --jq .sub_claim_prefix`.
    Required and matched with StringEquals: a wildcard such as repo:<org>/<repo>:* would let any
    branch, pull request or tag of the repo assume the role, so the module has no default and
    rejects `*` and `?`. Every claim must name one of `github_repositories` under `github_org`.
  EOT
  type        = list(string)
  nullable    = false

  validation {
    condition     = length(var.subject_claims) > 0
    error_message = "subject_claims must list at least one exact claim, e.g. repo:<org>/<repo>:environment:production."
  }

  validation {
    condition     = alltrue([for c in var.subject_claims : length(regexall("[*?]", c)) == 0])
    error_message = "subject_claims must not contain * or ? — a wildcard trusts every workflow run of the repo."
  }

  validation {
    condition     = alltrue([for c in var.subject_claims : can(regex("^repo:([^/:@]+/[^/:@]+|[^/:@]+@[0-9]+/[^/:@]+@[0-9]+):.+$", c))])
    error_message = "Each subject_claims entry must look like repo:<org>/<repo>:<context> or repo:<org>@<org-id>/<repo>@<repo-id>:<context> (both IDs or neither)."
  }
}

variable "attach_default_permissions_policy" {
  description = "Attach the module's built-in policy (ECR/ECS/CodeDeploy/CloudFront/S3 actions on Resource \"*\"). Lab use only: it lets the role push to every repository and deploy every service in the account. Leave false and attach a least-privilege policy to `iam_role_name` from the caller."
  type        = bool
  default     = false
}

variable "iam_role_name" {
  description = "Friendly name of the role. If omitted, Terraform will assign a random, unique name."
  type        = string
  default     = "github-oidc-role"
}

variable "iam_role_description" {
  description = "Description of the role"
  type        = string
  default     = "IAM role to enable GitHub OIDC access"
}

variable "max_session_duration" {
  default     = 3600
  description = "Maximum session duration in seconds."
  type        = number
}

variable "iam_role_path" {
  default     = "/"
  description = "Path to the IAM role."
  type        = string
}

variable "passrole_target_role_arns" {
  description = "Roles the built-in policy may pass to ecs-tasks.amazonaws.com. Read only when attach_default_permissions_policy = true."
  type        = list(string)
  default     = []
}

variable "tags" {
  type        = map(string)
  description = "Tags to apply to resources"
  default     = {}
}

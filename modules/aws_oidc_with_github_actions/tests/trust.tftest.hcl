# Proves the trust is fail-closed. Runs offline with mock providers:
#   terraform init -backend=false && terraform test

mock_provider "aws" {
  mock_data "aws_iam_policy_document" {
    defaults = {
      json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}"
    }
  }
  mock_data "aws_iam_openid_connect_provider" {
    defaults = {
      arn = "arn:aws:iam::111111111111:oidc-provider/token.actions.githubusercontent.com"
    }
  }
}

variables {
  app_name             = "prod-demo"
  create_oidc_provider = false
  github_org           = "liongarden"
  github_repositories  = ["welfan-remark"]
  subject_claims       = ["repo:liongarden/welfan-remark:environment:production"]
}

run "exact_claim_is_trusted_with_string_equals_and_no_policy" {
  command = plan

  assert {
    condition = alltrue([
      for c in data.aws_iam_policy_document.assume_role.statement[0].condition :
      c.test == "StringEquals"
    ])
    error_message = "every trust condition must be StringEquals"
  }
  assert {
    condition = toset(one([
      for c in data.aws_iam_policy_document.assume_role.statement[0].condition :
      c.values if c.variable == "token.actions.githubusercontent.com:sub"
    ])) == toset(["repo:liongarden/welfan-remark:environment:production"])
    error_message = "the sub condition must be exactly the claims given"
  }
  assert {
    condition     = length(aws_iam_role_policy_attachment.policy) == 0 && length(aws_iam_policy.github_actions_policy) == 0
    error_message = "no built-in policy by default"
  }
}

run "wildcard_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:liongarden/welfan-remark:*"]
  }
  expect_failures = [var.subject_claims]
}

run "question_mark_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:liongarden/welfan-remark:environment:prod?ction"]
  }
  expect_failures = [var.subject_claims]
}

run "empty_rejected" {
  command = plan
  variables {
    subject_claims = []
  }
  expect_failures = [var.subject_claims]
}

run "malformed_rejected" {
  command = plan
  variables {
    subject_claims = ["liongarden/welfan-remark"]
  }
  expect_failures = [var.subject_claims]
}

run "claim_for_unlisted_repo_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:liongarden/other-repo:environment:production"]
  }
  expect_failures = [aws_iam_role.github]
}

run "claim_for_other_org_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:evil/welfan-remark:environment:production"]
  }
  expect_failures = [aws_iam_role.github]
}

run "built_in_policy_only_when_asked" {
  command = plan
  variables {
    attach_default_permissions_policy = true
    passrole_target_role_arns         = ["arn:aws:iam::111111111111:role/x"]
  }
  assert {
    condition     = length(aws_iam_role_policy_attachment.policy) == 1
    error_message = "opt-in attaches the built-in policy"
  }
}

# Repositories created, renamed or transferred after 2026-07-15 issue
# `repo:<org>@<org-id>/<repo>@<repo-id>:<context>`. The IDs are part of the exact string.
run "immutable_subject_is_trusted_as_given" {
  command = plan
  variables {
    subject_claims = ["repo:liongarden@123456/welfan-remark@456789:environment:production"]
  }
  assert {
    condition = toset(one([
      for c in data.aws_iam_policy_document.assume_role.statement[0].condition :
      c.values if c.variable == "token.actions.githubusercontent.com:sub"
    ])) == toset(["repo:liongarden@123456/welfan-remark@456789:environment:production"])
    error_message = "the IDs must reach the trust policy unchanged"
  }
}

run "immutable_subject_for_unlisted_repo_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:liongarden@123456/other-repo@456789:environment:production"]
  }
  expect_failures = [aws_iam_role.github]
}

run "immutable_subject_for_other_org_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:evil@123456/welfan-remark@456789:environment:production"]
  }
  expect_failures = [aws_iam_role.github]
}

# GitHub issues both IDs or neither: a claim with one of them can never match a token.
run "half_immutable_subject_rejected" {
  command = plan
  variables {
    subject_claims = ["repo:liongarden/welfan-remark@456789:environment:production"]
  }
  expect_failures = [var.subject_claims]
}

mock_provider "aws" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = {
      cloud    = "aws"
      id       = "acme-orders-dev"
      cloud_id = "111122223333"
      app      = "orders"
      env      = "dev"
      region   = "us-east-1"
    }
    naming     = { pattern = "acme-orders-dev-{resource}" }
    tags       = {}
    network    = null
    guardrails = {}
  }
  name     = "api"
  services = ["ecs-tasks.amazonaws.com"]
}

run "boundary" {
  assert {
    condition     = aws_iam_role.this.permissions_boundary == "arn:aws:iam::111122223333:policy/factory-permissions-boundary"
    error_message = "boundary missing"
  }

  assert {
    condition     = aws_iam_role.this.name == "acme-orders-dev-api" && output.role_name == "acme-orders-dev-api"
    error_message = "the role is named by the boundary's pattern"
  }

  assert {
    condition     = length(aws_iam_role_policy.this) == 0 && length(aws_iam_role_policy_attachment.this) == 0
    error_message = "a role with no statements and no policies gets no rights"
  }
}

run "trust_is_limited_to_this_account" {
  assert {
    condition = jsondecode(aws_iam_role.this.assume_role_policy) == {
      Version = "2012-10-17"
      Statement = [{
        Effect    = "Allow"
        Principal = { Service = "ecs-tasks.amazonaws.com" }
        Action    = ["sts:AssumeRole"]
        Condition = { StringEquals = { "aws:SourceAccount" = "111122223333" } }
      }]
    }
    error_message = "only this account's use of the service may assume the role"
  }
}

# EC2 sends no source account, so a condition on it would stop the instance from getting the role.
# Pod Identity and EKS Auto Mode also tag the session.
run "trust_per_service" {
  variables {
    services = ["pods.eks.amazonaws.com", "ec2.amazonaws.com", "eks.amazonaws.com", "bedrock.amazonaws.com", "dlm.amazonaws.com", "backup.amazonaws.com"]
  }

  assert {
    condition = jsondecode(aws_iam_role.this.assume_role_policy).Statement == [
      {
        Effect    = "Allow"
        Principal = { Service = "backup.amazonaws.com" }
        Action    = ["sts:AssumeRole"]
      },
      {
        Effect    = "Allow"
        Principal = { Service = "bedrock.amazonaws.com" }
        Action    = ["sts:AssumeRole"]
        Condition = { StringEquals = { "aws:SourceAccount" = "111122223333" } }
      },
      {
        Effect    = "Allow"
        Principal = { Service = "dlm.amazonaws.com" }
        Action    = ["sts:AssumeRole"]
        Condition = { StringEquals = { "aws:SourceAccount" = "111122223333" } }
      },
      {
        Effect    = "Allow"
        Principal = { Service = "ec2.amazonaws.com" }
        Action    = ["sts:AssumeRole"]
      },
      {
        Effect    = "Allow"
        Principal = { Service = "eks.amazonaws.com" }
        Action    = ["sts:AssumeRole", "sts:TagSession"]
        Condition = { StringEquals = { "aws:SourceAccount" = "111122223333" } }
      },
      {
        Effect    = "Allow"
        Principal = { Service = "pods.eks.amazonaws.com" }
        Action    = ["sts:AssumeRole", "sts:TagSession"]
      },
    ]
    error_message = "one trust statement per service, each with what that service supports"
  }
}

# The statements must reach the policy as written: no key added, none turned into another type.
run "statements_and_policies" {
  variables {
    statements = [
      {
        Effect    = "Allow"
        Action    = ["s3:GetObject"]
        Resource  = ["arn:aws:s3:::acme-orders-dev-data/*"]
        Condition = { Bool = { "aws:SecureTransport" = "true" } }
      },
      {
        Effect    = "Allow"
        Action    = ["bedrock:InvokeModel", "bedrock:Retrieve"]
        Resource  = ["arn:aws:bedrock:us-east-1::foundation-model/a", "arn:aws:bedrock:us-east-1::foundation-model/b"]
        Condition = { Bool = { "aws:SecureTransport" = "true" } }
      },
    ]
    managed_policy_arns = ["arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.this[0].policy) == {
      Version = "2012-10-17"
      Statement = [
        {
          Effect    = "Allow"
          Action    = ["s3:GetObject"]
          Resource  = ["arn:aws:s3:::acme-orders-dev-data/*"]
          Condition = { Bool = { "aws:SecureTransport" = "true" } }
        },
        {
          Effect    = "Allow"
          Action    = ["bedrock:InvokeModel", "bedrock:Retrieve"]
          Resource  = ["arn:aws:bedrock:us-east-1::foundation-model/a", "arn:aws:bedrock:us-east-1::foundation-model/b"]
          Condition = { Bool = { "aws:SecureTransport" = "true" } }
        },
      ]
    }
    error_message = "the statements must be the role's policy, unchanged"
  }

  assert {
    condition     = aws_iam_role_policy.this[0].role == "acme-orders-dev-api" && aws_iam_role_policy.this[0].name == "acme-orders-dev-api"
    error_message = "the inline policy belongs to this role"
  }

  assert {
    condition     = [for a in aws_iam_role_policy_attachment.this : [a.role, a.policy_arn]] == [["acme-orders-dev-api", "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"]]
    error_message = "the managed policies are attached"
  }
}

run "long_names_fit_iam" {
  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev", cloud_id = "111122223333", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev-{resource}" }
      tags       = {}
      network    = null
      guardrails = {}
    }
    name = "a-long-role-name-for-tests"
  }

  assert {
    condition     = aws_iam_role.this.name == "acme-ooooooooooooooooooooooooooooooooooooooooo-dev-a-long-2b06b3"
    error_message = "role names are at most 64 characters"
  }
}

# Statements need not look alike: an Action may be a string or a list, a Condition there or not.
run "mixed_statements" {
  variables {
    statements = [
      { Effect = "Allow", Action = "s3:GetObject", Resource = "*" },
      {
        Effect    = "Allow"
        Action    = ["bedrock:InvokeModel"]
        Resource  = ["*"]
        Condition = { Bool = { "aws:SecureTransport" = "true" } }
      },
      { Sid = "Read", Effect = "Allow", Action = ["s3:ListBucket"], Resource = "*", Condition = { StringLike = { "s3:prefix" = ["a/*"] } } },
    ]
  }

  assert {
    condition = jsondecode(aws_iam_role_policy.this[0].policy).Statement == [
      { Effect = "Allow", Action = "s3:GetObject", Resource = "*" },
      {
        Effect    = "Allow"
        Action    = ["bedrock:InvokeModel"]
        Resource  = ["*"]
        Condition = { Bool = { "aws:SecureTransport" = "true" } }
      },
      { Sid = "Read", Effect = "Allow", Action = ["s3:ListBucket"], Resource = "*", Condition = { StringLike = { "s3:prefix" = ["a/*"] } } },
    ]
    error_message = "each statement keeps its own shape"
  }
}

run "statements_not_a_list" {
  command = plan

  variables {
    statements = { Effect = "Allow", Action = "*", Resource = "*" }
  }

  expect_failures = [var.statements]
}

run "statements_a_string" {
  command = plan

  variables {
    statements = "Allow"
  }

  expect_failures = [var.statements]
}

# The factory's own roles are named factory-..., and guardrails protect them by name.
run "factory_name_from_the_resource" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "acme-orders-dev", cloud_id = "111122223333", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "{resource}" }
      tags       = {}
      network    = null
      guardrails = {}
    }
    name = "factory-deploy"
  }

  expect_failures = [aws_iam_role.this]
}

run "factory_name_from_the_pattern" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "factory-orders-dev", cloud_id = "111122223333", app = "orders", env = "dev", region = "us-east-1" }
      naming     = { pattern = "Factory-orders-dev-{resource}" }
      tags       = {}
      network    = null
      guardrails = {}
    }
  }

  expect_failures = [aws_iam_role.this]
}

run "no_service" {
  command = plan

  variables {
    services = []
  }

  expect_failures = [var.services]
}

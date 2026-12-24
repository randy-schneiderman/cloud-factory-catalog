module "name" {
  source = "../names"

  pattern    = var.context.naming.pattern
  name       = var.name
  max_length = 64
}

locals {
  account_id = var.context.boundary.cloud_id

  # Services that AWS documents as sending aws:SourceAccount when they assume a role. A condition
  # on a key a service does not send would stop it from assuming the role. Not proven live.
  sends_source_account = ["bedrock.amazonaws.com", "dlm.amazonaws.com", "ecs-tasks.amazonaws.com", "eks.amazonaws.com"]
  # EKS Pod Identity and EKS Auto Mode also tag the session. Not proven live.
  tags_session = ["eks.amazonaws.com", "pods.eks.amazonaws.com"]

  trust = [for service in sort(distinct(var.services)) : merge(
    {
      Effect    = "Allow"
      Principal = { Service = service }
      Action = concat(["sts:AssumeRole"],
      contains(local.tags_session, service) ? ["sts:TagSession"] : [])
    },
    # A for expression, because both branches of a conditional must have the same type.
    { for key, value in { StringEquals = { "aws:SourceAccount" = local.account_id } } :
    "Condition" => { (key) = value } if contains(local.sends_source_account, service) },
  )]
}

resource "aws_iam_role" "this" {
  name                 = module.name.value
  permissions_boundary = "arn:aws:iam::${local.account_id}:policy/factory-permissions-boundary"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = local.trust
  })

  lifecycle {
    # The factory's own roles are named factory-..., and guardrails protect them by name.
    precondition {
      condition     = !startswith(lower(module.name.value), "factory")
      error_message = "The role would be named ${module.name.value}: names starting with factory are kept for the factory's own roles."
    }
  }
}

resource "aws_iam_role_policy" "this" {
  count = length(var.statements) > 0 ? 1 : 0

  name = module.name.value
  role = aws_iam_role.this.name
  policy = jsonencode({
    Version   = "2012-10-17"
    Statement = var.statements
  })
}

# count, not for_each: an ARN may be known only once its policy is created.
resource "aws_iam_role_policy_attachment" "this" {
  count = length(var.managed_policy_arns)

  role       = aws_iam_role.this.name
  policy_arn = var.managed_policy_arns[count.index]
}

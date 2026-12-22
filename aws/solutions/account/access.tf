# People get read-only access through IAM Identity Center. Its instance belongs to the management
# account and is found only in its home region, which is the provider's region here.
locals {
  # The managed policy of each role. All are read-only.
  read_policies = {
    reader         = "arn:aws:iam::aws:policy/ReadOnlyAccess"
    auditor        = "arn:aws:iam::aws:policy/SecurityAudit"
    billing_reader = "arn:aws:iam::aws:policy/AWSBillingReadOnlyAccess"
  }

  roles        = toset([for grant in var.access : grant.role])
  identity_arn = one(data.aws_ssoadmin_instances.this.arns)
}

data "aws_ssoadmin_instances" "this" {
  lifecycle {
    postcondition {
      condition     = length(self.arns) == 1
      error_message = "No IAM Identity Center instance in this region, or more than one. Enable Identity Center for the organization, and set factory_state.region in the company spec to its home region."
    }
  }
}

# Names are shared by the whole Identity Center instance and hold at most 32 characters.
resource "aws_ssoadmin_permission_set" "this" {
  for_each = local.roles

  name         = "${each.key}-${substr(sha256(var.boundary.id), 0, 6)}"
  description  = "${each.key} of ${var.boundary.id}"
  instance_arn = local.identity_arn
}

resource "aws_ssoadmin_managed_policy_attachment" "this" {
  for_each = local.roles

  instance_arn       = local.identity_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.key].arn
  managed_policy_arn = local.read_policies[each.key]
}

resource "aws_ssoadmin_account_assignment" "this" {
  for_each = { for grant in var.access : "${grant.role}/${grant.group_id}" => grant }

  instance_arn       = local.identity_arn
  permission_set_arn = aws_ssoadmin_permission_set.this[each.value.role].arn
  principal_type     = "GROUP"
  principal_id       = each.value.group_id
  target_type        = "AWS_ACCOUNT"
  target_id          = aws_organizations_account.this.id

  # Nobody gets in before the guardrails hold.
  depends_on = [
    aws_ssoadmin_managed_policy_attachment.this,
    aws_organizations_policy_attachment.guardrails,
    aws_organizations_policy_attachment.public_storage,
  ]
}

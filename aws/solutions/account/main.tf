locals {
  # The role the factory assumes. AWS creates it with the account and lets the management account
  # assume it.
  admin_role = "arn:aws:iam::${aws_organizations_account.this.id}:role/FactoryAdmin"
}

resource "aws_organizations_account" "this" {
  name      = var.boundary.id
  email     = var.boundary.email
  parent_id = var.boundary.place_id
  role_name = "FactoryAdmin"

  # Without this, the permission set of a billing_reader shows nothing.
  iam_user_access_to_billing = "ALLOW"

  close_on_deletion = false

  # An account is never destroyed or replaced by a run: it would lose its guardrails, and maybe
  # leave the organization.
  lifecycle {
    prevent_destroy = true
  }
}

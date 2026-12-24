locals {
  # Without org.parent_id the tree starts at the root. An existing organization always has one.
  top = coalesce(var.org.parent_id, var.org.root_id)

  # The OUs of each depth, by path: every place of the hierarchy and every parent of one.
  segments = [for path in var.hierarchy : split("/", path)]
  paths = {
    for depth in range(1, 6) : depth => toset([
      for parts in local.segments : join("/", slice(parts, 0, depth)) if length(parts) >= depth
    ])
  }

  unit_ids = merge(
    { for path, unit in aws_organizations_organizational_unit.level1 : path => unit.id },
    { for path, unit in aws_organizations_organizational_unit.level2 : path => unit.id },
    { for path, unit in aws_organizations_organizational_unit.level3 : path => unit.id },
    { for path, unit in aws_organizations_organizational_unit.level4 : path => unit.id },
    { for path, unit in aws_organizations_organizational_unit.level5 : path => unit.id },
  )
}

# One resource for each depth, because a resource cannot be its own parent. No OU is ever
# destroyed: AWS detaches its policies first and only then refuses to delete an OU that holds
# accounts, which would leave them without guardrails.
resource "aws_organizations_organizational_unit" "level1" {
  for_each = local.paths[1]

  lifecycle {
    prevent_destroy = true
  }

  name      = reverse(split("/", each.key))[0]
  parent_id = local.top
}

resource "aws_organizations_organizational_unit" "level2" {
  for_each = local.paths[2]

  lifecycle {
    prevent_destroy = true
  }

  name      = reverse(split("/", each.key))[0]
  parent_id = aws_organizations_organizational_unit.level1[replace(each.key, "//[^/]*$/", "")].id
}

resource "aws_organizations_organizational_unit" "level3" {
  for_each = local.paths[3]

  lifecycle {
    prevent_destroy = true
  }

  name      = reverse(split("/", each.key))[0]
  parent_id = aws_organizations_organizational_unit.level2[replace(each.key, "//[^/]*$/", "")].id
}

resource "aws_organizations_organizational_unit" "level4" {
  for_each = local.paths[4]

  lifecycle {
    prevent_destroy = true
  }

  name      = reverse(split("/", each.key))[0]
  parent_id = aws_organizations_organizational_unit.level3[replace(each.key, "//[^/]*$/", "")].id
}

resource "aws_organizations_organizational_unit" "level5" {
  for_each = local.paths[5]

  lifecycle {
    prevent_destroy = true
  }

  name      = reverse(split("/", each.key))[0]
  parent_id = aws_organizations_organizational_unit.level4[replace(each.key, "//[^/]*$/", "")].id
}

# Guardrails are not here: `account` applies them to each account. The SERVICE_CONTROL_POLICY
# policy type is enabled on the organization root by the company, once.
resource "aws_organizations_policy" "this" {
  for_each = { for policy in var.policies : policy.name => policy }

  name    = each.key
  type    = "SERVICE_CONTROL_POLICY"
  content = each.value.document
}

resource "aws_organizations_policy_attachment" "this" {
  for_each = { for policy in var.policies : policy.name => policy }

  policy_id = aws_organizations_policy.this[each.key].id
  target_id = local.unit_ids[each.value.place]

  # A policy that moves to another place is attached there before it is detached here.
  lifecycle {
    create_before_destroy = true
  }
}

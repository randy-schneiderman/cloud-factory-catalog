# Each guardrail that has a constraint on Google Cloud, as organization policies on this project.
# A guardrail whose value restricts nothing has none: the project then follows the folders above.

locals {
  # The one rule of each constraint. Which form it takes is Google's choice for the constraint.
  rules = {
    "gcp.resourceLocations" = {
      guardrail = "allowed_regions"
      allowed   = [for region in sort(distinct(var.guardrails.allowed_regions)) : "in:${region}-locations"]
    }

    "compute.vmExternalIpAccess"                         = { guardrail = "public_ip", deny_all = "TRUE" }
    "sql.restrictPublicIp"                               = { guardrail = "public_ip", enforce = "TRUE" }
    "compute.restrictLoadBalancerCreationForTypes"       = { guardrail = "public_ip", denied = ["in:EXTERNAL"] }
    "compute.restrictProtocolForwardingCreationForTypes" = { guardrail = "public_ip", allowed = ["INTERNAL"] }
    "run.allowedIngress"                                 = { guardrail = "public_ip", allowed = ["internal"] }

    "storage.publicAccessPrevention" = { guardrail = "public_storage", enforce = "TRUE" }

    "iam.disableServiceAccountKeyCreation" = { guardrail = "identity_keys", enforce = "TRUE" }
    "iam.disableServiceAccountKeyUpload"   = { guardrail = "identity_keys", enforce = "TRUE" }
    "storage.restrictAuthTypes"            = { guardrail = "identity_keys", denied = ["in:ALL_HMAC_SIGNED_REQUESTS"] }
  }
  # The policies this project gets, spelled out in full. A list of what is denied is merged with a
  # folder's policy for the same constraint: a denial wins, so a stricter folder still holds.
  # Everything else replaces the folder's policy. Merged, the regions that one allows would be
  # allowed here too.
  policies = { for constraint, rule in local.rules : constraint => {
    inherit  = can(rule.denied)
    deny_all = try(rule.deny_all, null)
    enforce  = try(rule.enforce, null)
    allowed  = try(tolist(rule.allowed), null)
    denied   = try(tolist(rule.denied), null)
  } if var.guardrails[rule.guardrail] != "allowed" }
}

resource "google_org_policy_policy" "guardrail" {
  for_each = local.policies

  parent = "projects/${google_project.this.project_id}"
  name   = "projects/${google_project.this.project_id}/policies/${each.key}"

  spec {
    inherit_from_parent = each.value.inherit

    rules {
      deny_all = each.value.deny_all
      enforce  = each.value.enforce

      dynamic "values" {
        for_each = each.value.allowed == null && each.value.denied == null ? [] : [each.value]
        content {
          allowed_values = values.value.allowed
          denied_values  = values.value.denied
        }
      }
    }
  }
}

# Belongs to no guardrail, so no value and no exception lifts it: no default service account of this
# project gets a role by itself. In place before the APIs that bring such an account. Compute Engine's
# is older than the project's first policy, see main.tf.
locals {
  default_grants = { constraint = "iam.automaticIamGrantsForDefaultServiceAccounts", enforce = "TRUE" }
}

resource "google_org_policy_policy" "default_grants" {
  parent = "projects/${google_project.this.project_id}"
  name   = "projects/${google_project.this.project_id}/policies/${local.default_grants.constraint}"

  spec {
    rules {
      enforce = local.default_grants.enforce
    }
  }
}

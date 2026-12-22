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
}

resource "google_org_policy_policy" "guardrail" {
  for_each = toset([for constraint, rule in local.rules : constraint if var.guardrails[rule.guardrail] != "allowed"])

  parent = "projects/${google_project.this.project_id}"
  name   = "projects/${google_project.this.project_id}/policies/${each.key}"

  spec {
    # Replace a folder's policy for the same constraint. Merged with it, the regions that one
    # allows would be allowed here too.
    inherit_from_parent = false

    rules {
      deny_all = try(local.rules[each.key].deny_all, null)
      enforce  = try(local.rules[each.key].enforce, null)

      dynamic "values" {
        for_each = can(local.rules[each.key].allowed) || can(local.rules[each.key].denied) ? [local.rules[each.key]] : []
        content {
          allowed_values = try(values.value.allowed, null)
          denied_values  = try(values.value.denied, null)
        }
      }
    }
  }
}

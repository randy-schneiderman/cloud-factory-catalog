# Each guardrail that has a constraint on Google Cloud, as organization policies on this project.
# A guardrail whose value restricts nothing has none: the project then follows the folders above.

locals {
  denied = {
    public_ip      = ["compute.vmExternalIpAccess", "sql.restrictPublicIp"]
    public_storage = ["storage.publicAccessPrevention"]
    identity_keys  = ["iam.disableServiceAccountKeyCreation", "iam.disableServiceAccountKeyUpload"]
  }

  constraints = toset(concat(["gcp.resourceLocations"],
  flatten([for guardrail, constraints in local.denied : constraints if var.guardrails[guardrail] == "denied"])))
}

resource "google_org_policy_policy" "guardrail" {
  for_each = local.constraints

  parent = "projects/${google_project.this.project_id}"
  name   = "projects/${google_project.this.project_id}/policies/${each.key}"

  spec {
    # Replace a folder's policy for the same constraint. Merged with it, the regions that one
    # allows would be allowed here too.
    inherit_from_parent = false

    rules {
      # compute.vmExternalIpAccess takes a list of VMs, so it is denied for all. The others but
      # gcp.resourceLocations are on or off.
      deny_all = each.key == "compute.vmExternalIpAccess" ? "TRUE" : null
      enforce  = contains(["compute.vmExternalIpAccess", "gcp.resourceLocations"], each.key) ? null : "TRUE"

      dynamic "values" {
        for_each = each.key == "gcp.resourceLocations" ? [var.guardrails.allowed_regions] : []
        content {
          allowed_values = [for region in sort(distinct(values.value)) : "in:${region}-locations"]
        }
      }
    }
  }
}

# The company's own policies, passed on as written. A document is Organization Policy v2 Policy
# JSON. Anything in it that is not mapped here stops the plan, so that no rule is lost.

locals {
  documents   = [for policy in var.policies : try(jsondecode(policy.document), null)]
  constraints = [for document in local.documents : try(regex("^policies/([A-Za-z0-9._-]+)$", document.name)[0], null)]

  # Whether a document names a field twice: jsondecode keeps the last and drops the others, so the
  # names in the text are more than those left after decoding. A name is a text before a colon.
  repeated = [for index, policy in var.policies : try(
    length([for found in regexall("\"(?:[^\"\\\\]|\\\\.)*\"\\s*(:?)", policy.document) : found if found[0] == ":"]) !=
    length([for found in regexall("\"(?:[^\"\\\\]|\\\\.)*\"\\s*(:?)", jsonencode(local.documents[index])) : found if found[0] == ":"]),
  false)]

  # The policies by place and constraint: a policy renamed in the company spec stays the same
  # resource. A list of more than one is refused below.
  by_place = { for index, policy in var.policies :
  (local.constraints[index] == null ? "invalid/${policy.name}" : "${policy.place}/${local.constraints[index]}") => index... }

  # Every JSON object of each document, with the fields that are mapped in it and their types.
  objects = [for document in local.documents : flatten([
    { at = "", value = document, fields = { name = "string", spec = "object", dryRunSpec = "object" } },
    [for spec in ["spec", "dryRunSpec"] : [
      { at = "${spec}.", value = try(document[spec], null), fields = { rules = "objects", inheritFromParent = "boolean", reset = "boolean" } },
      [for number, rule in try(flatten([document[spec].rules]), []) : [
        { at = "${spec}.rules[${number}].", value = rule, fields = { enforce = "boolean", allowAll = "boolean", denyAll = "boolean", values = "object", condition = "object", parameters = "object" } },
        { at = "${spec}.rules[${number}].values.", value = try(rule.values, null), fields = { allowedValues = "strings", deniedValues = "strings" } },
        { at = "${spec}.rules[${number}].condition.", value = try(rule.condition, null), fields = { expression = "string", title = "string", description = "string", location = "string" } },
      ]],
    ]],
  ])]

  # The type of a JSON value shows in the first character of its encoding.
  problems = [for objects in local.objects : flatten([for object in objects : [
    for field, value in object.value : (
      !contains(keys(object.fields), field) ? "${object.at}${field} is not a field this module maps" :
      value == null ? "" :
      {
        string  = startswith(jsonencode(value), "\"")
        boolean = contains(["true", "false"], jsonencode(value))
        object  = startswith(jsonencode(value), "{")
        # Entry by entry: a list of mixed entries does not convert to one type.
        objects = try(startswith(jsonencode(value), "[") && alltrue([for entry in value : startswith(jsonencode(entry), "{")]), false)
        strings = try(startswith(jsonencode(value), "[") && alltrue([for entry in value : startswith(jsonencode(entry), "\"")]), false)
      }[object.fields[field]] ? "" : "${object.at}${field} must be ${object.fields[field] == "objects" ? "a list of objects" : object.fields[field] == "strings" ? "a list of strings" : "of type ${object.fields[field]}"}"
    )
  ] if startswith(jsonencode(object.value), "{")])]

  # Each spec and dryRunSpec in the provider's terms. A field that is left out stays null.
  specs = [for document in local.documents : { for spec in ["spec", "dryRunSpec"] : spec => [
    for body in [try(document[spec], null)] : {
      inherit_from_parent = try(body.inheritFromParent, null)
      reset               = try(body.reset, null)
      rules = [for rule in try(flatten([body.rules]), []) : {
        enforce    = try(upper(tostring(rule.enforce)), null)
        allow_all  = try(upper(tostring(rule.allowAll)), null)
        deny_all   = try(upper(tostring(rule.denyAll)), null)
        parameters = one([for parameters in [try(rule.parameters, null)] : jsonencode(parameters) if parameters != null])
        values = [for values in [try(rule.values, null)] : {
          allowed_values = try(values.allowedValues, null)
          denied_values  = try(values.deniedValues, null)
        } if values != null]
        condition = [for condition in [try(rule.condition, null)] : {
          expression  = try(condition.expression, null)
          title       = try(condition.title, null)
          description = try(condition.description, null)
          location    = try(condition.location, null)
        } if condition != null]
      } if rule != null]
    } if body != null
  ] }]
}

resource "google_org_policy_policy" "this" {
  for_each = local.by_place

  parent = try(local.folders[var.policies[each.value[0]].place].name, "")
  name   = try("${local.folders[var.policies[each.value[0]].place].name}/policies/${local.constraints[each.value[0]]}", "")

  dynamic "spec" {
    for_each = local.specs[each.value[0]]["spec"]
    content {
      inherit_from_parent = spec.value.inherit_from_parent
      reset               = spec.value.reset

      dynamic "rules" {
        for_each = spec.value.rules
        content {
          enforce    = rules.value.enforce
          allow_all  = rules.value.allow_all
          deny_all   = rules.value.deny_all
          parameters = rules.value.parameters

          dynamic "values" {
            for_each = rules.value.values
            content {
              allowed_values = values.value.allowed_values
              denied_values  = values.value.denied_values
            }
          }

          dynamic "condition" {
            for_each = rules.value.condition
            content {
              expression  = condition.value.expression
              title       = condition.value.title
              description = condition.value.description
              location    = condition.value.location
            }
          }
        }
      }
    }
  }

  dynamic "dry_run_spec" {
    for_each = local.specs[each.value[0]]["dryRunSpec"]
    content {
      inherit_from_parent = dry_run_spec.value.inherit_from_parent
      reset               = dry_run_spec.value.reset

      dynamic "rules" {
        for_each = dry_run_spec.value.rules
        content {
          enforce    = rules.value.enforce
          allow_all  = rules.value.allow_all
          deny_all   = rules.value.deny_all
          parameters = rules.value.parameters

          dynamic "values" {
            for_each = rules.value.values
            content {
              allowed_values = values.value.allowed_values
              denied_values  = values.value.denied_values
            }
          }

          dynamic "condition" {
            for_each = rules.value.condition
            content {
              expression  = condition.value.expression
              title       = condition.value.title
              description = condition.value.description
              location    = condition.value.location
            }
          }
        }
      }
    }
  }

  lifecycle {
    precondition {
      condition     = local.constraints[each.value[0]] != null
      error_message = "Policy ${var.policies[each.value[0]].name}: the document must be a JSON object whose name is policies/<constraint>, such as policies/compute.disableSerialPortAccess. JSON that cannot be read, a field written twice with different kinds of value included, ends here too."
    }

    precondition {
      condition     = !local.repeated[each.value[0]]
      error_message = "Policy ${var.policies[each.value[0]].name}: the document names a field twice in one object. All but the last would be dropped, so correct the document."
    }

    precondition {
      condition     = length(each.value) == 1
      error_message = "Policies ${join(" and ", [for index in each.value : var.policies[index].name])} set the same constraint at ${var.policies[each.value[0]].place}. A folder has one policy for each constraint: put their rules in one."
    }

    precondition {
      condition     = contains(var.hierarchy, var.policies[each.value[0]].place)
      error_message = "Policy ${var.policies[each.value[0]].name}: its place ${var.policies[each.value[0]].place} is not in hierarchy."
    }

    precondition {
      condition     = length(compact(local.problems[each.value[0]])) == 0
      error_message = "Policy ${var.policies[each.value[0]].name}: ${join("; ", compact(local.problems[each.value[0]]))}. Nothing is dropped, so correct the document: use the API's spelling, such as inheritFromParent, and remove etag and updateTime from an exported policy."
    }

    precondition {
      condition     = try(local.documents[each.value[0]].spec != null, false) || try(local.documents[each.value[0]].dryRunSpec != null, false)
      error_message = "Policy ${var.policies[each.value[0]].name}: the document has neither spec nor dryRunSpec, so it would set no rule."
    }
  }
}

# The company's own policies. A document is the `properties` object of an Azure Policy definition.
# Anything in it that is not passed on stops the plan, so that nothing is lost.

locals {
  policies  = { for policy in var.policies : policy.name => policy }
  documents = { for name, policy in local.policies : name => try(jsondecode(policy.document), null) }

  # The fields this module passes on, and their types. The type of a JSON value shows in the first
  # character of its encoding.
  types = {
    displayName = "string", description = "string", mode = "string", policyType = "string"
    metadata    = "object", parameters = "object", policyRule = "object"
  }
  opening = { string = "\"", object = "{" }

  # The effects that act without an identity on the assignment, in lower case.
  effects = ["addtonetworkgroup", "append", "audit", "auditifnotexists", "deny", "denyaction", "disabled", "manual"]

  objects = { for name, document in local.documents : name => startswith(jsonencode(document), "{") }

  # The effect of each rule. It may name a parameter, whose default then holds, as this module
  # passes no values.
  effect    = { for name, document in local.documents : name => try(tostring(document.policyRule.then.effect), null) }
  parameter = { for name, effect in local.effect : name => try(regex("(?i)^\\[\\s*parameters\\(\\s*'([^']+)'\\s*\\)\\s*\\]$", effect)[0], null) }
  acts = { for name, document in local.documents : name =>
    local.parameter[name] == null ? local.effect[name] : try(tostring(document.parameters[local.parameter[name]].defaultValue), null)
  }

  # Whether a document names a field twice: jsondecode keeps the last and drops the others, so the
  # names in the text are more than those left after decoding. A name is a text before a colon.
  repeated = { for name, policy in local.policies : name => try(
    length([for found in regexall("\"(?:[^\"\\\\]|\\\\.)*\"\\s*(:?)", policy.document) : found if found[0] == ":"]) !=
    length([for found in regexall("\"(?:[^\"\\\\]|\\\\.)*\"\\s*(:?)", jsonencode(local.documents[name])) : found if found[0] == ":"]),
  false) }

  problems = { for name, document in local.documents : name => concat(
    [for is_object in [local.objects[name]] : "the document must be a JSON object, the properties of a policy definition; text that cannot be read as JSON ends here too" if !is_object],

    [for field, value in try({ for key, entry in document : key => entry }, {}) :
    "${field} is not a field this module passes on" if local.objects[name] && !contains(keys(local.types), field)],

    [for field, value in try({ for key, entry in document : key => entry }, {}) :
      "${field} must be of type ${local.types[field]}"
    if local.objects[name] && contains(keys(local.types), field) && value != null && !startswith(jsonencode(value), try(local.opening[local.types[field]], "?"))],

    [for field in ["mode", "policyRule"] : "${field} is missing" if local.objects[name] && try(document[field], null) == null],

    [for type in [try(document.policyType, null)] : "policyType must be Custom or left out" if type != null && try(tostring(type) != "Custom", true)],

    [for field, value in try({ for key, entry in document.parameters : key => entry }, {}) :
    "parameter ${field} has no defaultValue, and this module passes no values to a policy" if try(value.defaultValue, null) == null],

    # The provider reads a parameter into a fixed set of fields.
    flatten([for field, value in try({ for key, entry in document.parameters : key => entry }, {}) :
      [for key in try(keys(value), []) : "parameter ${field}: ${key} is not a field this module passes on" if !contains(["type", "allowedValues", "defaultValue", "metadata"], key)]
    ]),

    [for effect in [local.effect[name]] : "policyRule has no then.effect" if effect == null && try(document.policyRule, null) != null],

    [for acts in [local.acts[name]] : (
      acts == null ? "its effect is the parameter ${local.parameter[name]}, which has no default" :
      "its effect ${acts} is not one this module can assign. deployIfNotExists and modify need an identity, a location and role grants on the assignment; the module assigns only ${join(", ", local.effects)}"
    ) if local.effect[name] != null && try(!contains(local.effects, lower(acts)), true)],
  ) }
}

# Azure's limits: 64 characters for a definition's name and 24 for an assignment's at a management
# group.
module "definition_name" {
  source   = "../../modules/names"
  for_each = local.policies

  pattern    = "{resource}"
  name       = each.key
  max_length = 64
}

module "assignment_name" {
  source   = "../../modules/names"
  for_each = local.policies

  pattern    = "{resource}"
  name       = each.key
  max_length = 24
}

resource "azurerm_policy_definition" "this" {
  for_each = local.policies

  name                = module.definition_name[each.key].value
  management_group_id = try(local.groups[each.value.place].id, local.top)
  policy_type         = "Custom"

  mode         = try(coalesce(local.documents[each.key].mode), "All")
  display_name = try(coalesce(local.documents[each.key].displayName, each.key), each.key)
  description  = try(tostring(local.documents[each.key].description), null)
  metadata     = try(local.documents[each.key].metadata == null ? null : jsonencode(local.documents[each.key].metadata), null)
  parameters   = try(local.documents[each.key].parameters == null ? null : jsonencode(local.documents[each.key].parameters), null)
  policy_rule  = try(local.documents[each.key].policyRule == null ? null : jsonencode(local.documents[each.key].policyRule), null)

  lifecycle {
    precondition {
      condition     = length(local.problems[each.key]) == 0
      error_message = "Policy ${each.key}: ${join("; ", local.problems[each.key])}."
    }

    precondition {
      condition     = !local.repeated[each.key]
      error_message = "Policy ${each.key}: the document names a field twice in one object. All but the last would be dropped, so correct the document."
    }

    precondition {
      condition     = contains(var.hierarchy, each.value.place)
      error_message = "Policy ${each.key}: its place ${each.value.place} is not in hierarchy."
    }

    precondition {
      condition = (length([for name in module.definition_name : name if lower(name.value) == lower(module.definition_name[each.key].value)]) == 1 &&
      length([for name in module.assignment_name : name if lower(name.value) == lower(module.assignment_name[each.key].value)]) == 1)
      error_message = "Policy ${each.key}: its shortened name is another policy's name too. Rename one of them."
    }
  }
}

resource "azurerm_management_group_policy_assignment" "this" {
  for_each = local.policies

  name                 = module.assignment_name[each.key].value
  management_group_id  = azurerm_policy_definition.this[each.key].management_group_id
  policy_definition_id = azurerm_policy_definition.this[each.key].id
  enforce              = true
  display_name         = azurerm_policy_definition.this[each.key].display_name
  description          = azurerm_policy_definition.this[each.key].description
}

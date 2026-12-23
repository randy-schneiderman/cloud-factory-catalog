"""A tiny catalog of stand-in items, enough to run the whole chain on every cloud.

Each stub declares the inputs and outputs of the factory's contract and creates one or two
resources. The tests of the harness use it, so that the harness is proven before a cloud has items.
"""
import json
import shutil
from pathlib import Path

import harness
from cloud_factory.documents import dump_yaml

_FOUNDATION = ("company", "starting_point", "org", "hierarchy", "policies", "tags")
_ACCOUNT = ("boundary", "access", "org", "guardrails", "log_destination", "tags", "network")
_BOUNDARY = ("boundary", "deploy_subject", "guardrails", "log_destination", "tags", "network",
             "state_bucket")
_LIMITS = {"azurerm": ">= 5.16, < 6", "aws": ">= 6.75, < 7", "google": ">= 8.12, < 9"}
_ALL_BY_CLOUD = '${{for name in keys(var.guardrails) : name => "cloud"}}'

# What the simulated provider returns for each cloud's account.
_MOCKS = {
    "azure": ("azurerm_subscription", {"subscription_id": harness.AZURE_SUBSCRIPTION}),
    "aws": ("aws_organizations_account", {"id": "222233334444"}),
    "gcp": ("google_project", {"number": "123456789012"}),
}
_ACCOUNTS = {
    "azure": {
        "resource": {"azurerm_subscription": {"this": {
            "count": "${var.boundary.existing_id == null ? 1 : 0}",
            "subscription_name": "${var.boundary.id}",
            "billing_scope_id": "${var.org.billing_id}"}}},
        "cloud_id": "${var.boundary.existing_id == null ? "
                    "one(azurerm_subscription.this[*].subscription_id) : "
                    "var.boundary.existing_id}",
        "admin_role": None},
    "aws": {
        "resource": {"aws_organizations_account": {"this": {
            "name": "${var.boundary.id}", "email": "${var.boundary.email}",
            "lifecycle": {"prevent_destroy": True}}}},
        "cloud_id": "${aws_organizations_account.this.id}",
        "admin_role": "arn:aws:iam::${aws_organizations_account.this.id}:role/FactoryAdmin"},
    "gcp": {
        "resource": {"google_project": {"this": {
            "name": "${var.boundary.id}", "project_id": "${var.boundary.id}"}}},
        "cloud_id": "${google_project.this.project_id}",
        "admin_role": None},
}
_BOUNDARIES = {
    "azure": {
        "state": {"bucket": "tfstate", "prefix": "apps/", "storage_account": "${var.state_bucket}"},
        "deploy_identity": {"deploy_as": "client-1", "auth": "oidc", "tenant_id": "tenant-1"}},
    "aws": {
        "state": {"bucket": "${var.state_bucket}", "prefix": "apps/",
                  "region": "${var.boundary.region}"},
        "deploy_identity": {"deploy_as": "arn:aws:iam::${var.boundary.cloud_id}:role/deploy",
                            "auth": "oidc"}},
    "gcp": {
        "state": {"bucket": "${var.state_bucket}", "prefix": "apps/"},
        "deploy_identity": {"deploy_as": "deploy@example.com", "auth": "oidc",
                            "provider": "projects/1/locations/global/workloadIdentityPools/p/"
                                        "providers/github"}},
}
# One named resource, and one whose name only has to be unique inside the first.
_APPS = {
    "azure": {
        "azurerm_resource_group": {"this": {
            "name": "${local.name}", "location": "${var.context.boundary.region}"}},
        "azurerm_storage_account": {"this": {
            "name": "${replace(local.name, \"-\", \"\")}",
            "resource_group_name": "${azurerm_resource_group.this.name}",
            "location": "${var.context.boundary.region}",
            "account_tier": "Standard", "account_replication_type": "LRS"}}},
    "aws": {
        "aws_iam_role": {"this": {"name": "${local.name}", "assume_role_policy": "{}"}},
        "aws_iam_role_policy": {"this": {
            "name": "access", "role": "${aws_iam_role.this.id}", "policy": "{}"}}},
    "gcp": {
        "google_service_account": {"this": {"account_id": "${local.name}"}}},
}
_NAMES = {"aws": {"nested": {"aws_iam_role_policy": "the role in `role`"}}}
# On gcp, clashes that no name shows: a role ID and a setting that both uses write. The other two
# are the same in both uses and harmless.
CLASHES = {
    "google_project_iam_custom_role": {"this": {
        "role_id": "ordersReader", "title": "${local.name}",
        "permissions": ["storage.buckets.get"]}},
    "google_compute_project_metadata_item": {"this": {"key": "app", "value": "orders"}},
    "google_project_service": {"this": {"service": "run.googleapis.com"}},
    "google_project_iam_member": {"this": {
        "project": "acme-orders-dev", "role": "roles/viewer", "member": "group:a@acme.example"}},
}


# Stand-ins for what test_wiring.py reads: two modules, and a solution that calls both and `names`.
# Only Terraform's own `terraform_data`, so that no provider is needed.
_WIRED = {
    "aws/modules/names/main.tf": """\
output "value" {
  value = "acme"
}
""",
    "aws/modules/queue/main.tf": """\
resource "terraform_data" "this" {
  count = 1
  input = "queue"
}
""",
    "aws/modules/store/main.tf": """\
variable "size" {
  type = string
}

variable "days" {
  type = number
}

variable "password" {
  type      = string
  sensitive = true
}

resource "terraform_data" "this" {
  input = {
    size = var.size
    days = var.days
    none = {}
    policy = jsonencode({
      Version   = "2012-10-17"
      Statement = [{ Effect = "Allow", Action = ["db:Read"], Resource = "*" }]
    })
  }
}

resource "terraform_data" "extra" {
  count = 0
}

data "terraform_remote_state" "none" {
  count   = 0
  backend = "local"
}

resource "terraform_data" "secret" {
  input = { user = "app", password = var.password }
}

resource "terraform_data" "whole" {
  input = sensitive({ user = "app" })
}

resource "terraform_data" "later" {
  input = { id = terraform_data.this.id, size = var.size }
}
""",
    "aws/solutions/thing/main.tf": """\
variable "size" {
  type    = string
  default = "small"
}

variable "days" {
  type    = number
  default = 7
}

module "names" {
  source = "../../modules/names"
}

module "queue" {
  source = "../../modules/queue"
}

module "store" {
  source = "../../modules/store"

  size     = var.size
  days     = var.days
  password = "hunter2"
}
""",
    "aws/solutions/thing/tests/thing.tftest.hcl": """\
run "wired" {
  variables {
    size = "large"
    days = 14
  }
}

# A state of its own: after an apply, a plan knows every ID.
run "planned" {
  command   = plan
  state_key = "planned"
}

run "without_queue" {
  state_key = "without_queue"

  override_module {
    target = module.queue
  }
}

run "twice" {
  command = plan
}

# The runs below cannot show that something is absent.
run "nothing" {
  state_key = "nothing"

  override_module {
    target = module.queue
  }

  override_module {
    target = module.store
  }
}

run "targeted" {
  command   = plan
  state_key = "targeted"

  plan_options {
    target = [module.queue]
  }
}

run "refreshed" {
  plan_options {
    mode = refresh-only
  }
}
""",
    "aws/solutions/thing/tests/more.tftest.hcl": """\
run "twice" {
  command = plan
}
""",
}


# A solution that reaches `queue` through a wrapper of its own, which is no item.
_NESTED = {
    "aws/modules/queue/main.tf": _WIRED["aws/modules/queue/main.tf"],
    "aws/solutions/nested/wrap/main.tf": """\
module "inner" {
  source = "../../../modules/queue"
}

resource "terraform_data" "plain" {
  input = "plain"
}

resource "terraform_data" "spare" {
  count = 0
}
""",
    "aws/solutions/nested/main.tf": """\
variable "off" {
  type    = bool
  default = false
}

module "outer" {
  source   = "./wrap"
  for_each = toset(["a"])
}

module "off" {
  source = "../../modules/queue"
  count  = var.off ? 1 : 0
}

# So that a run shows something even when it overrides a whole module.
resource "terraform_data" "root" {
  input = "root"
}
""",
    "aws/solutions/nested/tests/nested.tftest.hcl": """\
run "wired" {}

run "enabled" {
  state_key = "enabled"

  variables {
    off = true
  }
}

run "no_inner" {
  state_key = "no_inner"

  override_module {
    target = module.outer.module.inner
  }
}

run "no_off" {
  state_key = "no_off"

  override_module {
    target = module.off
  }

  variables {
    off = true
  }
}
""",
    # An override at the top of a file holds for each of its runs.
    "aws/solutions/nested/tests/bare.tftest.hcl": """\
override_module {
  target = module.outer
}

run "bare" {
  state_key = "bare"
}
""",
}


def _write(catalog: Path, files: dict[str, str]) -> None:
    for path, text in files.items():
        (catalog / path).parent.mkdir(parents=True, exist_ok=True)
        (catalog / path).write_text(text)


def write_wired(catalog: Path) -> Path:
    """`aws/solutions/thing` and the modules it calls, in HCL. There is no wiring.yaml yet."""
    _write(catalog, _WIRED)
    return catalog / "aws" / "solutions" / "thing"


def write_nested(catalog: Path) -> Path:
    """`aws/solutions/nested`, in HCL. There is no wiring.yaml yet."""
    _write(catalog, _NESTED)
    return catalog / "aws" / "solutions" / "nested"


def write_item(catalog: Path, path: str, inputs, outputs: dict, *, settings: dict | None = None,
               required=(), example: dict | None = None, **terraform) -> None:
    """Write one item: `item.yaml`, `main.tf.json` and, if given, `tests/example.yaml`."""
    cloud, folder, name = path.split("/")
    provider = harness.PROVIDERS[cloud]
    here = catalog / path
    (here / "tests").mkdir(parents=True)
    (here / "item.yaml").write_text(dump_yaml({
        "schema": "catalog-item/v1", "item": f"{cloud}/{name}", "tier": folder.removesuffix("s"),
        "version": "0.1.0", "fits": "a test", "needs_network": False, "uses": [],
        "outputs": list(outputs),
        "settings": {"type": "object", "additionalProperties": False,
                     "properties": settings or {}, "required": list(required)}}))
    (here / "main.tf.json").write_text(json.dumps({
        "terraform": {"required_providers": {
            provider: {"source": f"hashicorp/{provider}", "version": _LIMITS[provider]}}},
        "variable": {key: {"type": "any"} for key in inputs},
        "output": {key: {"value": value} for key, value in outputs.items()},
        **terraform}))
    if example is not None:
        (here / "tests" / "example.yaml").write_text(dump_yaml(example))


def write_catalog(catalog: Path, clouds=("azure", "aws", "gcp")) -> Path:
    """A catalog with the factory's three items and `api-postgres` for each cloud."""
    for cloud in clouds:
        resource, values = _MOCKS[cloud]
        mocks = catalog / cloud / "mocks"
        mocks.mkdir(parents=True)
        lines = "".join(f"    {key} = {json.dumps(value)}\n" for key, value in values.items())
        (mocks / f"{cloud}.tfmock.hcl").write_text(
            f'mock_resource "{resource}" {{\n  defaults = {{\n{lines}  }}\n}}\n')
        if cloud in _NAMES:
            (catalog / cloud / "names.yaml").write_text(dump_yaml(_NAMES[cloud]))
        write_item(catalog, f"{cloud}/solutions/foundation", _FOUNDATION,
                   {"place_ids": '${{for place in var.hierarchy : place => "id-${place}"}}'})
        write_account(catalog, cloud, _ACCOUNTS[cloud]["admin_role"])
        write_item(catalog, f"{cloud}/solutions/boundary", _BOUNDARY, _BOUNDARIES[cloud])
        write_api(catalog, cloud)
    return catalog


def write_account(catalog: Path, cloud: str, admin_role: str | None,
                  enforced_by: str = _ALL_BY_CLOUD) -> None:
    """Write the stub `account`, in place of one that is there."""
    path = f"{cloud}/solutions/account"
    shutil.rmtree(catalog / path, ignore_errors=True)
    write_item(catalog, path, _ACCOUNT,
               {"cloud_id": _ACCOUNTS[cloud]["cloud_id"], "admin_role": admin_role,
                "enforced_by": enforced_by}, resource=_ACCOUNTS[cloud]["resource"])


def write_api(catalog: Path, cloud: str, resource_name: str = "${var.name}",
              outputs: dict | None = None, more: dict | None = None) -> None:
    """Write the stub `api-postgres`, in place of one that is there. `more` are resources to add."""
    path = f"{cloud}/solutions/api-postgres"
    shutil.rmtree(catalog / path, ignore_errors=True)
    write_item(
        catalog, path, ("context",), outputs or {"url": "https://${local.name}.example.com"},
        settings={"name": {"type": "string"}, "image": {"type": "string"}}, required=["image"],
        example={"image": "registry.example.com/orders:1"},
        variable={"context": {"type": "any"}, "image": {"type": "string"},
                  "name": {"type": "string", "default": "api"}},
        locals={"name": f'${{replace(var.context.naming.pattern, "{{resource}}", '
                        f'"{resource_name}")}}'},
        resource={**_APPS[cloud], **(more or {})})


# One resource that a place in the hierarchy must not lose, and one refusal. Only Terraform's own
# `terraform_data`, so that a plan needs no provider.
PROTECTED = """\
variable "policies" {
  type = list(object({ name = string, place = string, document = string }))

  validation {
    condition     = alltrue([for policy in var.policies : policy.place != "nowhere"])
    error_message = "A place must be in hierarchy, such as workloads/prod."
  }
}

resource "terraform_data" "this" {
  input = var.policies

  lifecycle {
    prevent_destroy = true
  }
}
"""


def write_protected(catalog: Path, path: str, main_tf: str = PROTECTED,
                    protection: str | None = None) -> Path:
    """An item written in HCL, as real items are, with `tests/protection.yaml` if given. It is all
    that test_protection.py reads, so there is no `item.yaml`."""
    here = catalog / path
    (here / "tests").mkdir(parents=True, exist_ok=True)
    (here / "main.tf").write_text(main_tf)
    if protection is not None:
        (here / "tests" / "protection.yaml").write_text(protection)
    return here

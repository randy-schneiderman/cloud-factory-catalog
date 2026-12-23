# cloud-factory-catalog

The Terraform behind the cloud factory: everything it builds on Azure, AWS and GCP. The factory
itself, a separate repo, checks a company's specs and writes the Terraform roots that call the
items kept here.

**Status: early work, not proven in a live org.** The tests run every item, and every root the
factory writes, in real Terraform, but against simulated providers. That finds wrong wiring,
missing inputs and rules that do not hold. It does not show that a cloud accepts the result.

Licensed under [Apache 2.0](LICENSE).

## The three tiers

| Tier | Folder | What it is | Who uses it |
|---|---|---|---|
| Module | `<cloud>/modules/` | a building block, such as naming or a private bucket | solutions and blueprints |
| Solution | `<cloud>/solutions/` | one working thing, such as an API with a database | teams, when no blueprint fits |
| Blueprint | `<cloud>/blueprints/` | a complete design made of modules and solutions | teams, first choice |

An item may use items of a lower tier only. Clouds are spelled `azure`, `aws` and `gcp`.

Three solutions on each cloud are for the factory alone: `foundation`, `account` and `boundary`.

## Run the tests

You need:

- Linux or macOS, git and Python 3.11 or later with `pytest`, `PyYAML` and `jsonschema`. With
  pip 25.1 or later: `python3 -m pip install --group test`
- Terraform 1.11 or later on the `PATH`, or its full path in `TERRAFORM`. If `terraform`
  on your `PATH` is a version manager's shim, such as that of tfenv or asdf, set `TERRAFORM` to the
  real program: the shim may look for its settings in your home folder, which most commands do not
  see
- the factory's repo beside this one, as `../cloud-factory`, or the path of its `src` folder in
  `CLOUD_FACTORY_SRC`
- access to `registry.terraform.io`, to fetch the providers

No cloud account is needed. No cloud's environment variables reach Terraform. Only `terraform init`
uses the network and sees your home folder, for your Terraform settings. Every other command gets
an empty home folder, so it cannot read a stored login.

```sh
# every day: one cloud, or one item with -k <name>
python3 -m pytest -q tests/test_items.py tests/test_chain.py tests/test_shared.py -k aws

# before a merge: everything
python3 -m pytest -q
```

The second also tests the harness, which takes a minute or two.

Providers are kept in `TF_PLUGIN_CACHE_DIR` if it is set, or else in `.terraform-cache/`, which
git ignores. `terraform init` runs one at a time, also when two test runs share a cache.

| Test file | What it runs |
|---|---|
| `test_items.py` | each item's format check, `validate` and own tests; the factory's check of every `item.yaml` |
| `test_wiring.py` | what each item [hands to its modules](#what-an-item-hands-to-its-modules), read from the run `test_items.py` makes |
| `test_chain.py` | foundation, account, boundary, handoff and app in order, each fed by the one before |
| `test_shared.py` | each solution and blueprint against [`shared_settings.yaml`](#settings-every-cloud-shares) |
| `test_harness.py` | the harness itself, on `sample_item/` and on small stand-in items from `stubs.py`. The stand-ins of a cloud are skipped once it has its own `boundary` |

## Add an item

Nothing under `tests/` needs an edit: items and clouds are found by their folders.

1. Make `<cloud>/<tier>s/<name>/` with these files:

   | File | Holds |
   |---|---|
   | `item.yaml` | name, tier, version, settings and outputs, as the factory reads them |
   | `versions.tf` | `required_version` and the limits of each provider |
   | `variables.tf`, `main.tf`, `outputs.tf` | the Terraform. No `provider` or `backend` block |
   | `README.md` | what it builds, its limits, and what is not proven live |
   | `tests/*.tftest.hcl` | its own tests. An item without one fails |
   | `tests/example.yaml` | solutions and blueprints for teams: a value for each required setting and nothing else. `{}` if there are none |
   | `tests/wiring.yaml` | solutions and blueprints that call a module: [what they hand to it](#what-an-item-hands-to-its-modules) |

2. Write the tests against the simulated provider that all of the cloud's items share:

   ```hcl
   mock_provider "aws" {
     source = "../../mocks"
   }

   mock_provider "time" {}
   ```

   Without the second one, a `time_sleep` really waits.
3. Run `python3 -m pytest -q tests/test_items.py tests/test_chain.py tests/test_shared.py -k <name>`.

Repeat every rule of a setting in `item.yaml` as a `validation` of the variable. A value that
comes from another item's output is unknown when the factory checks the spec. Every integer setting
needs a whole-number validation, such as `floor(var.port) == var.port`, since Terraform's `number`
accepts 1.5.

### Settings every cloud shares

`shared_settings.yaml` lists the settings and outputs of the solutions and blueprints for teams,
which are the same on every cloud. Copy an item's `settings` into the `properties` of its
`item.yaml` as they stand, with its `required` and `outputs`. Give each variable in `variables.tf`
the same default, and none to a required one.

A setting your cloud alone has is fine if its description starts with `azure only:`, `aws only:` or
`gcp only:`.

`python3 -m pytest -q tests/test_shared.py` checks this and names the items that are not there
yet. It also tries values on every setting of an item, shared or not: each one `item.yaml` refuses
must be refused by a `validation`, and each one it accepts must pass. Both checks use
`terraform console` on `variables.tf` alone, so a `validation` there may not use a local or anything
else declared in another file.

The values are made from the schema. Where none of them breaks it, the test says so: list your own,
some refused and some accepted, in the item's `tests/candidates.yaml`. It helps for any pattern of
your own, since a `validation` that is too strict only shows with a value that should pass:

```yaml
kubernetes_version: ["1.31", "2.0"]
```

### Add a cloud's shared parts

| File | Holds |
|---|---|
| `<cloud>/mocks/<provider>.tfmock.hcl` | realistic values for what the provider computes: valid IDs, ARNs and emails. Anything not listed is random text |
| `<cloud>/names.yaml` | optional. Adjusts the check for names that clash, [below](#names-that-clash) |

The chain tests of a cloud start once it has a `boundary` item. They then need `foundation` and
`account` too. Each other solution or blueprint joins with its `item.yaml`. An item folder without
an `item.yaml` stops the chain of its whole cloud, so write that file first.

- The test company is `acme` and its boundary `acme-orders-dev`. Its answers are in
  `tests/harness.py`.
- On azure the network is in subscription `33333333-3333-3333-3333-333333333333`, so the mocks
  must give a new subscription that ID. The chain also runs with that subscription supplied by a
  person, as `existing_id`: `test_chain_with_a_supplied_subscription`.
- `admin_role` must hold the account's ID on aws, and be null on azure and gcp.

Python tests for one cloud go in a new file, `tests/test_<cloud>.py`. The fixtures `company_for` and
`chain` are there to use:

```python
def test_two_apis(chain):
    c = chain("aws", "new")  # chain(cloud, starting_point, existing_id=None)
    uses = [{"solution": "aws/api-postgres", "name": name, "no_blueprint_fits": "a test",
             "settings": {"name": name, "image": "registry.example.com/orders:1"}}
            for name in ("one", "two")]
    outputs = c.app(uses)  # {use name: {output: value}}
    assert outputs["one"]["url"]
```

`c.company`, `c.foundation`, `c.account`, `c.boundary` and `c.handoff` hold what each step gave.
Terraform keeps no output that is null, so a null one is missing from the three in the middle.

### Names that clash

Each solution and blueprint for teams is used twice in one boundary, with the setting `name` set to
`one` and `two`. The test fails when:

- two resources of one type have the same name. These settings count as names: `name`, `bucket`,
  `identifier`, `service_name`, `account_id`, `secret_id`, `dataset_id`, `repository_id`,
  `role_id`, `workload_identity_pool_id`, `final_snapshot_identifier`, `family` (not of a
  parameter group), `cluster_identifier`, `function_name` and `custom_subdomain_name`
- a resource has exactly the same settings in both uses. If it has no name, put the name in its
  description
- the item has a `google_*_iam_binding` or `google_*_iam_policy`, which takes away access that
  others were given. Use `google_*_iam_member`. `names.yaml` cannot exempt these

Not checked:

- a name that is not known at plan time, such as one built from another resource's ID
- the settings of a resource that waits for such a value, though its name still is
- `time_*`, `random_*`, `google_project_service` and `google_*_iam_member`, which two uses may
  repeat

`<cloud>/names.yaml` adjusts this:

```yaml
# Types to skip, because the name only has to be unique inside another resource, and which one.
nested:
  azurerm_postgresql_flexible_server_database: the server
# More settings that hold a name.
also: [workspace_name]
```

### What an item hands to its modules

A `*.tftest.hcl` cannot read what is inside a child module, so a setting that a solution drops or
swaps on the way there passes every test. List what your item relies on in its `tests/wiring.yaml`,
under that name only:

```yaml
- run: wired           # a run of the item's own tests
  expect:              # resource address: the attributes to compare
    module.database.aws_db_instance.this:
      backup_retention_period: 14
      multi_az: true
    module.service.module.task_role.aws_iam_role_policy.this[0]:
      policy: {json: {Statement: [{Action: ["secretsmanager:GetSecretValue"]}]}}
  absent: [module.service.aws_lb_listener.http]
```

Every solution and blueprint, other than `foundation`, `account` and `boundary`, that calls a module
or another item must name under `expect` at least one address in each, except `modules/names`. Any
other item may have the file too.

`python3 -m pytest -q tests/test_items.py tests/test_wiring.py -k <name>` checks it. The two share
one run of Terraform.

**The run** is one in `tests/*.tftest.hcl`, with a name no other file of the item uses. A run that
applies is best: at plan time, IDs and other computed values are not known. So that a dropped or
swapped setting shows:

- set each setting the item hands on to something other than its default
- give IDs that must be told apart their own values with `override_resource`, in a run with its own
  `state_key`. The mocks give every resource of a type the same ID and ARN
- do not use `override_module` on a module you look into: it then has no resources

**An address** is written as Terraform writes it, with `[0]` or `["key"]` where there is one. When
one is not found, the message lists those the run has. `absent` also fails for any instance of the
address, and for everything inside a module. It also fails when the run has nothing in the address's
module, but a misspelled resource type or name there passes.

**A value** is compared like this:

- a map: every name you give must be there and match. More names may be there, so an extra label or
  setting goes unnoticed. `{}` matches only an empty map
- a list, such as a nested block, which Terraform shows as a list also when there is one: the same
  number of entries, in the order Terraform shows them
- `{json: ...}`: a string of JSON, such as a policy, compared by the same two rules
- anything else: the same value of the same type, so `"512"` is not `512`
- a sensitive value is compared, and printed as `(sensitive)`

Only the attributes you name are compared. A plan does not show data sources.

## Release an item

A company approves an item at a version, and the factory reads it at a tag. After the change is on
the main branch:

1. Raise `version` in `item.yaml`, and in the `uses` of every item that names it. Those items get
   a new version too.
2. Run all the tests.
3. Tag the commit `<cloud>/<name>/v<version>` and push the tag:

   ```sh
   git tag aws/api-postgres/v0.1.0
   git push origin aws/api-postgres/v0.1.0
   ```

Never move or reuse a tag.

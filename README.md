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
- Terraform 1.11 or later on the `PATH`, or its full path in `TERRAFORM`
- the factory's repo beside this one, as `../cloud-factory`, or the path of its `src` folder in
  `CLOUD_FACTORY_SRC`
- access to `registry.terraform.io`, to fetch the providers

No cloud account is needed, and no credentials are passed to Terraform.

```sh
python3 -m pytest -q                              # everything
python3 -m pytest -q -k aws                       # one cloud
python3 -m pytest -q tests/test_items.py -k names # one item on every cloud that has it
```

Providers are kept in `TF_PLUGIN_CACHE_DIR` if it is set, or else in `.terraform-cache/`, which
git ignores. `terraform init` runs one at a time, also when two test runs share a cache.

| Test file | What it runs |
|---|---|
| `test_items.py` | each item's format check, `validate` and own tests; the factory's check of every `item.yaml` |
| `test_chain.py` | foundation, account, boundary, handoff and app in order, each fed by the one before |
| `test_harness.py` | the harness itself, on `sample_item/` and on small stand-in items from `stubs.py` |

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

2. Write the tests against the simulated provider that all of the cloud's items share:

   ```hcl
   mock_provider "aws" {
     source = "../../mocks"
   }

   mock_provider "time" {}
   ```

   Without the second one, a `time_sleep` really waits.
3. Run `python3 -m pytest -q -k <name>`.

Repeat every rule of a setting in `item.yaml` as a `validation` of the variable. A value that
comes from another item's output is unknown when the factory checks the spec.

### Add a cloud's shared parts

| File | Holds |
|---|---|
| `<cloud>/mocks/<provider>.tfmock.hcl` | realistic values for what the provider computes: valid IDs, ARNs and emails. Anything not listed is random text |
| `<cloud>/nested_names.yaml` | optional. Resource types whose name only has to be unique inside another resource, each with a word on what that is |

The chain tests of a cloud start once it has a `boundary` item. They then need `foundation` and
`account` too. Each other solution or blueprint joins with its `item.yaml`.

- The test company is `acme` and its boundary `acme-orders-dev`. Its answers are in
  `tests/harness.py`.
- On azure the network is in subscription `33333333-3333-3333-3333-333333333333`, so the mocks
  must give a new subscription that ID.
- One test uses `api-postgres` twice, named `one` and `two`, and fails if two resources of one type
  get the same name. A database inside each server may be called the same: list its type in
  `nested_names.yaml`, such as
  `azurerm_postgresql_flexible_server_database: the server`.
- Python tests for one cloud go in a new file, `tests/test_<cloud>.py`. The fixtures `chain` and
  `company_for` are there to use.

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

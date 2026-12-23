"""Tests of the harness itself, on `sample_item` and on a catalog of stubs."""
import os
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import harness
import pytest
import stubs
import test_wiring as wiring
from cloud_factory.boundaries import expand_request
from cloud_factory.catalog import load_item
from harness import TerraformError, run_item, run_root, tagged_copy

SAMPLE = Path(__file__).parent / "sample_item"
SAMPLE_ITEM = SAMPLE / "gcp" / "modules" / "sample"
CLOUDS = ("azure", "aws", "gcp")


def sample_root(**settings) -> dict:
    """A root as the factory writes it, with one use of the sample item."""
    source = ("git::https://example.com/acme/catalog.git//gcp/modules/sample"
              "?ref=gcp/sample/v0.1.0")
    return {
        "terraform": {"required_version": ">= 1.11.0",
                      "backend": {"gcs": {"bucket": "acme-state", "prefix": "apps"}}},
        "provider": {"google": {"project": "acme-orders-dev", "region": "us-east1"}},
        "module": {"sample": {"source": source, "name": "reader", **settings}},
        "output": {name: {"value": f"${{module.sample.{name}}}"}
                   for name in ("email", "details", "nothing")},
    }


# ---- run_root ----

def test_run_root_returns_outputs(tmp_path):
    root = sample_root()
    started = time.monotonic()
    outputs = run_root(root, "gcp", tmp_path, SAMPLE)
    # Terraform keeps no output that is null, so `nothing` is absent, as it is in real life.
    assert outputs == {"email": "sample@acme-orders-dev.iam.gserviceaccount.com",
                       "details": {"name": "reader", "note": None}}
    assert time.monotonic() - started < 600, "the item's 10 minute wait must be simulated"
    assert root == sample_root(), "the root passed in must not be changed"


def test_run_root_reports_terraform_errors(tmp_path):
    catalog = tmp_path / "catalog"
    shutil.copytree(SAMPLE, catalog)
    (catalog / "gcp" / "modules" / "sample" / "outputs.tf").write_text(
        'output "email" {\n  value = google_service_account.gone.email\n}\n')
    with pytest.raises(TerraformError) as caught:
        run_root(sample_root(), "gcp", tmp_path / "root", catalog)
    assert any("Reference to undeclared resource" in problem and "outputs.tf:2" in problem
               for problem in caught.value.problems)


def test_run_root_reports_errors_of_the_root(tmp_path):
    with pytest.raises(TerraformError, match='main.tf.json.*named "colour"'):
        run_root(sample_root(colour="red"), "gcp", tmp_path, SAMPLE)


def test_run_root_never_contacts_a_cloud(tmp_path, monkeypatch):
    for name in list(os.environ):
        if name.startswith(("AWS_", "ARM_", "GOOGLE_")):
            monkeypatch.delenv(name)
    assert run_root(sample_root(), "gcp", tmp_path, SAMPLE)["details"]["name"] == "reader"


def test_terraform_gets_no_credentials_and_no_network(monkeypatch):
    for name in ("AWS_ACCESS_KEY_ID", "ARM_CLIENT_SECRET", "GOOGLE_CREDENTIALS", "TF_VAR_name"):
        monkeypatch.setenv(name, "from-the-machine")
    for online in (True, False):
        assert "from-the-machine" not in harness.terraform_environment(online).values()
    monkeypatch.setenv("HTTPS_PROXY", "http://proxy.example.com")
    assert harness.terraform_environment(True)["HTTPS_PROXY"] == "http://proxy.example.com"
    assert harness.terraform_environment(False)["HTTPS_PROXY"] == "http://127.0.0.1:9"


def test_terraform_comes_from_the_variable_or_the_path(tmp_path, monkeypatch):
    monkeypatch.delenv("TERRAFORM", raising=False)
    monkeypatch.setenv("PATH", str(tmp_path))
    with pytest.raises(TerraformError, match="set TERRAFORM"):
        harness.terraform_binary()
    (tmp_path / "terraform").touch(mode=0o755)
    assert harness.terraform_binary() == str(tmp_path / "terraform")
    monkeypatch.setenv("TERRAFORM", "/opt/terraform")
    assert harness.terraform_binary() == "/opt/terraform"


def test_only_init_can_read_stored_logins(tmp_path, monkeypatch):
    home = tmp_path / "home"
    (home / ".aws").mkdir(parents=True)
    monkeypatch.setenv("HOME", str(home))
    monkeypatch.setenv("TF_CLI_CONFIG_FILE", str(home / "terraform.rc"))
    program = tmp_path / "terraform"
    program.write_text('#!/bin/sh\necho "$HOME,$(ls -A "$HOME"),$TF_CLI_CONFIG_FILE"\n')
    program.chmod(0o755)
    monkeypatch.setenv("TERRAFORM", str(program))

    def seen(command, **options):
        done = harness.run_terraform(tmp_path, tmp_path / "data", command, **options)
        return done.stdout.strip().split(",")

    assert seen("init", online=True) == [str(home), ".aws", str(home / "terraform.rc")]
    other_home, files, config = seen("test")
    assert other_home != str(home)
    assert (files, config) == ("", "")


# ---- names that clash when an item is used twice ----

def planned(address: str, unknown=(), **after) -> dict:
    """One resource of a plan, as Terraform's JSON has it."""
    return {"address": address, "mode": "managed", "type": address.split(".")[2],
            "provider_name": "p",
            "change": {"after": after, "after_unknown": dict.fromkeys(unknown, True)}}


def clashes(tmp_path, resource: str, one: dict, two: dict, names: str = "") -> list[str]:
    """What the check says of a resource with the settings `one` in one use and `two` in another.
    `ref` is a setting that must be given, `id` one that the provider computes."""
    (tmp_path / "aws").mkdir()
    if names:
        (tmp_path / "aws" / "names.yaml").write_text(names)
    block = {"attributes": {"ref": {"required": True}, "id": {"computed": True}}}
    plan = {"resource_changes": [planned(f"module.one.{resource}.this", **one),
                                 planned(f"module.two.{resource}.this", **two)],
            "provider_schemas": {"p": {"resource_schemas": {resource: {"block": block}}}}}
    return harness.repeated_names(plan, "aws", tmp_path)


@pytest.mark.parametrize("setting", (
    "name", "bucket", "role_id", "workload_identity_pool_id", "final_snapshot_identifier",
    "family", "cluster_identifier", "function_name", "custom_subdomain_name"))
def test_a_shared_name_is_a_clash(tmp_path, setting):
    assert clashes(tmp_path, "a_thing", {setting: "x", "tier": 1}, {setting: "x", "tier": 2}) == [
        f"{setting} x: module.one.a_thing.this, module.two.a_thing.this"]


def test_the_same_settings_are_a_clash(tmp_path):
    same = {"key": "app", "value": "orders", "unknown": ["id"]}
    assert clashes(tmp_path, "a_thing", same, same) == [
        "the same settings: module.one.a_thing.this, module.two.a_thing.this"]


def test_a_named_policy_is_checked(tmp_path):
    same = {"name": "x"}
    assert len(clashes(tmp_path, "aws_iam_policy", same, same)) == 1


@pytest.mark.parametrize("resource,settings", (
    ("google_project_iam_member", {"role": "roles/viewer"}),
    ("google_project_service", {"service": "run.googleapis.com"}),
    ("time_sleep", {"create_duration": "60s"}),
    ("random_id", {"byte_length": 4}),
    # The settings may differ in the one that is not known yet.
    ("a_thing", {"rule": "all", "unknown": ["ref"]}),
    # Here `family` is the kind of database.
    ("aws_db_parameter_group", {"family": "postgres17", "unknown": ["ref"]}),
))
def test_harmless_repeats_are_no_clash(tmp_path, resource, settings):
    assert clashes(tmp_path, resource, settings, settings) == []


def test_a_cloud_can_widen_and_narrow_the_check(tmp_path):
    names = "nested: { a_database: the server }\nalso: [label]\n"
    assert clashes(tmp_path, "a_database", {"name": "app"}, {"name": "app"}, names) == []
    shutil.rmtree(tmp_path / "aws")
    assert clashes(tmp_path, "a_thing", {"label": "x", "tier": 1}, {"label": "x", "tier": 2},
                   names) == ["label x: module.one.a_thing.this, module.two.a_thing.this"]


@pytest.mark.parametrize("names", ("", "nested: { google_project_iam_binding: the project }\n"))
@pytest.mark.parametrize("kind", ("google_project_iam_binding", "google_storage_bucket_iam_policy"))
def test_a_grant_that_replaces_others_is_always_reported(tmp_path, kind, names):
    member = kind.rpartition("_")[0] + "_member"
    assert clashes(tmp_path, kind, {"role": "a"}, {"role": "b"}, names) == [
        f"module.{use}.{kind}.this: takes away access that others were given; use {member}"
        for use in ("one", "two")]


@pytest.mark.parametrize("names,problem", (
    ("nestd: {}", "nestd: is not known; use only nested and also"),
    ("nested:", "nested: must be a map of resource type to what its name is unique in"),
    ("nested: [a_database]", "nested: must be a map"),
    ("nested: { a_database: }", "nested: must be a map"),
    ("also:", "also: must be a list of setting names"),
    ("also: key", "also: must be a list"),
    ("also: [1]", "also: must be a list"),
))
def test_a_wrong_names_file_is_refused(tmp_path, names, problem):
    with pytest.raises(ValueError, match=f"aws/names.yaml: {problem}"):
        clashes(tmp_path, "a_thing", {}, {}, names + "\n")


# ---- run_item ----

def test_run_item_accepts_the_sample():
    run_item(SAMPLE_ITEM)
    assert not list(SAMPLE.rglob(".terraform*")), "nothing may be left in the item's folder"


@pytest.fixture
def small_item(tmp_path):
    """An item that needs no provider, so that running it is quick."""
    (tmp_path / "main.tf").write_text('output "colour" {\n  value = "red"\n}\n')
    (tmp_path / "tests").mkdir()
    (tmp_path / "tests" / "colour.tftest.hcl").write_text(
        'run "colour" {\n  assert {\n    condition     = output.colour == "red"\n'
        '    error_message = "the colour must be red"\n  }\n}\n')
    run_item(tmp_path)
    return tmp_path


def test_run_item_wants_formatted_files(small_item):
    (small_item / "main.tf").write_text('output "colour" {\nvalue="red"\n}\n')
    with pytest.raises(TerraformError, match="main.tf: is not formatted"):
        run_item(small_item)


def test_run_item_reports_invalid_terraform(small_item):
    (small_item / "main.tf").write_text('output "colour" {\n  value = var.gone\n}\n')
    with pytest.raises(TerraformError, match="main.tf:2: Reference to undeclared input variable"):
        run_item(small_item)


def test_run_item_reports_a_failed_assertion(small_item):
    (small_item / "main.tf").write_text('output "colour" {\n  value = "blue"\n}\n')
    with pytest.raises(TerraformError, match="the colour must be red"):
        run_item(small_item)


def test_run_item_wants_a_test(small_item):
    (small_item / "tests" / "colour.tftest.hcl").unlink()
    with pytest.raises(TerraformError, match="no test ran"):
        run_item(small_item)


# ---- what an item hands to its modules: test_wiring.py ----

_THING = Path("aws/solutions/thing")
# Names each module the stub calls, so that only what a test adds is a problem.
_BOTH = """\
- run: wired
  expect:
    module.queue.terraform_data.this[0]: {input: queue}
    module.store.terraform_data.this: {input: {size: large, days: 14}}
"""


@pytest.fixture(scope="module")
def wired(tmp_path_factory):
    """The stub solution and what the harness got from running it, once for all these tests."""
    catalog = tmp_path_factory.mktemp("wired")
    return catalog, run_item(stubs.write_wired(catalog))


def wiring_problems(wired, text: str | None, file: str = "tests/wiring.yaml") -> list[str]:
    """The problems of the stub solution with `text` as its wiring.yaml."""
    catalog, done = wired
    here = catalog / _THING
    for old in [*here.glob("wiring.*"), *here.glob("tests/wiring.*")]:
        old.unlink()
    if text is not None:
        (here / file).write_text(text)
    return wiring.wiring_problems(_THING, done, catalog)


def wiring_problem(wired, text, *words):
    problems = wiring_problems(wired, text)
    assert len(problems) == 1, problems
    assert problems[0].startswith(f"{_THING.as_posix()}/tests/wiring.yaml: ")
    for word in words:
        assert word in problems[0], problems[0]
    return problems[0]


def expected(address: str, attributes: str, run: str = "wired") -> str:
    """`_BOTH` and one more entry."""
    return f"{_BOTH}- run: {run}\n  expect:\n    {address}: {attributes}\n"


def test_wiring_that_holds_is_no_problem(wired):
    assert wiring_problems(wired, _BOTH + """\
  absent: [module.store.terraform_data.gone, module.cache]
- run: planned
  expect:
    module.store.terraform_data.this:
      input:
        size: small
        none: {}
        policy: {json: {Version: 2012-10-17, Statement: [{Action: ["db:Read"]}]}}
""") == []


@pytest.mark.parametrize("wanted,found", (
    ("{size: small}", ('input.size: wanted "small", found "large"',)),
    ("{days: '14'}", ('input.days: wanted "14", found 14',)),
    ("{days: true}", ("input.days: wanted true, found 14",)),
    ("{gone: 1}", ("input has no gone", "days, none, policy, size")),
    ("{none: {a: 1}}", ("input.none has no a",)),
    ("{size: {a: 1}}", ('input.size: wanted {"a": 1}, found "large"',)),
    ("large", ('input: wanted "large", found {',)),
    ("{}", ("input: wanted {}, found {",)),
))
def test_wiring_shows_the_wanted_and_the_found_value(wired, wanted, found):
    wiring_problem(wired, expected("module.store.terraform_data.this", f"{{input: {wanted}}}"),
                   "run wired: module.store.terraform_data.this: ", *found)


@pytest.mark.parametrize("wanted,found", (
    ('{Statement: [{Action: ["db:Write"]}]}',
     ('policy.Statement[0].Action[0]: wanted "db:Write", found "db:Read"',)),
    ("{Statement: []}", ("policy.Statement: wanted 0 entries [], found 1 entries",)),
    ("{Statement: [{Condition: {}}]}",
     ("policy.Statement[0] has no Condition", "Action, Effect, Resource")),
))
def test_wiring_reads_json(wired, wanted, found):
    wiring_problem(wired, expected("module.store.terraform_data.this",
                                   f"{{input: {{policy: {{json: {wanted}}}}}}}"), *found)


def test_wiring_wants_json_where_it_says_json(wired):
    wiring_problem(wired,
                   expected("module.store.terraform_data.this", "{input: {size: {json: {}}}}"),
                   'input.size: is not JSON: "large"')


@pytest.mark.parametrize("wanted", (
    "{input: {password: wrong}}", "{input: {password: {json: {}}}}", "{input: {password: {a: 1}}}",
    "{input: wrong}",
))
def test_wiring_hides_sensitive_values(wired, wanted):
    problem = wiring_problem(wired, expected("module.store.terraform_data.secret", wanted),
                             "(sensitive)")
    assert "hunter2" not in problem


@pytest.mark.parametrize("wanted", ("{input: {gone: 1}}", "{input: {user: nobody}}", "{input: []}"))
def test_wiring_hides_what_is_inside_a_sensitive_value(wired, wanted):
    problem = wiring_problem(wired, expected("module.store.terraform_data.whole", wanted),
                             "(sensitive)")
    assert "app" not in problem.partition("terraform_data.whole")[2]


def test_wiring_compares_sensitive_values(wired):
    assert wiring_problems(wired, expected("module.store.terraform_data.secret",
                                           "{input: {password: hunter2}}")) == []


def test_wiring_wants_values_that_the_plan_knows(wired):
    wiring_problem(wired, expected("module.store.terraform_data.later", "{input: {id: x}}",
                                   "planned"),
                   "run planned: ", "input.id: is not known at plan time")
    wiring_problem(wired, expected("module.store.terraform_data.later", "{id: x}", "planned"),
                   "id: is not known at plan time")
    assert wiring_problems(wired, expected("module.store.terraform_data.later",
                                           "{input: {size: small}}", "planned")) == []


@pytest.mark.parametrize("entry,words", (
    ("- run: gone\n  absent: [a.b]", ("there is no run gone", "planned, twice, wired")),
    ("- run: twice\n  absent: [a.b]", ("run twice", "more.tftest.hcl", "thing.tftest.hcl")),
    ("- run: wired\n  expect: {module.store.terraform_data.gone: {input: 1}}",
     ("run wired: there is no module.store.terraform_data.gone",
      "module.queue.terraform_data.this[0], module.store.terraform_data.later")),
    ("- run: wired\n  expect: {module.queue.terraform_data.this: {input: queue}}",
     ("there is no module.queue.terraform_data.this;", "module.queue.terraform_data.this[0]")),
    ("- run: without_queue\n  expect: {'module.queue.terraform_data.this[0]': {input: queue}}",
     ("run without_queue: there is no module.queue",)),
    ("- run: wired\n  expect: {module.store.terraform_data.this: {colour: red}}",
     ("module.store.terraform_data.this has no colour; it has: ", "input")),
    ("- run: wired\n  absent: [module.store.terraform_data.this]",
     ("run wired: module.store.terraform_data.this must be absent",)),
    ("- run: wired\n  absent: [module.queue.terraform_data.this]",
     ("module.queue.terraform_data.this[0]",)),
    ("- run: wired\n  absent: [module.store]", ("module.store must be absent",)),
    ("- run: wired\n  absent: [module.stor.terraform_data.this]",
     ("the run has nothing in module.stor", "module.store.terraform_data.this")),
    ("- run: without_queue\n  absent: [module.queue.terraform_data.this]",
     ("the run has nothing in module.queue",)),
))
def test_wiring_fails_by_name_and_lists_what_there_is(wired, entry, words):
    wiring_problem(wired, _BOTH + entry + "\n", *words)


@pytest.mark.parametrize("text,words", (
    ("- run: wired\n  expects: {a.b: {c: 1}}\n", ("wiring[0]", "'expects' was unexpected")),
    ("- run: wired\n", ("wiring[0]: has neither expect nor absent",)),
    ("- absent: [a.b]\n", ("wiring[0]", "'run' is a required property")),
    ("- run: wired\n  expect: {}\n", ("wiring[0].expect",)),
    ("- run: wired\n  expect: {a.b: {}}\n", ("wiring[0].expect.a.b",)),
    ("- run: wired\n  absent: []\n", ("wiring[0].absent",)),
    ("[]\n", ("wiring",)),
    ("", ("wiring",)),
    ("run: wired\n", ("is not of type 'array'",)),
    ("- run: wired\n  run: planned\n  absent: [a.b]\n", ("wiring[0].run: appears twice",)),
    ("- run: [\n", ("line 2", "not valid YAML")),
))
def test_a_wrong_wiring_file_is_refused(wired, text, words):
    wiring_problem(wired, text, *words)


@pytest.mark.parametrize("file", ("wiring.yaml", "tests/wiring.yml"))
def test_a_misnamed_wiring_file_is_refused(wired, file):
    problems = wiring_problems(wired, _BOTH, file)
    assert problems == [f"{_THING.as_posix()}/{file}: is not read; the file is tests/wiring.yaml"]


@pytest.mark.parametrize("text,missing", (
    (None, ("queue", "store")),
    ("- run: wired\n  expect: {'module.queue.terraform_data.this[0]': {input: queue}}\n",
     ("store",)),
    # Saying only that something is not there checks nothing that was handed over.
    ("- run: wired\n  absent: [module.queue.terraform_data.gone, module.store.a.b]\n",
     ("queue", "store")),
))
def test_a_solution_must_check_each_module_it_calls(wired, text, missing):
    problems = wiring_problems(wired, text)
    assert [problem.partition("expect names nothing in ")[2] for problem in problems] == [
        f"module.{name}, which is called from aws/modules/{name}" for name in missing], problems


@pytest.mark.parametrize("path", ("aws/solutions/foundation", "aws/modules/thing"))
def test_the_factory_items_and_modules_need_no_wiring(wired, path):
    catalog, done = wired
    assert wiring.wiring_problems(Path(path), done, catalog) == []


def test_the_items_to_check_are_found(tmp_path):
    for folder in ("aws/solutions/api", "aws/solutions/account", "aws/blueprints/web",
                   "aws/modules/plain", "aws/modules/checked/tests", "aws/modules/typo",
                   "aws/solutions/boundary/tests"):
        (tmp_path / folder).mkdir(parents=True)
    for file in ("aws/modules/checked/tests/wiring.yaml", "aws/modules/typo/wiring.yml",
                 "aws/solutions/boundary/tests/wiring.yaml"):
        (tmp_path / file).write_text("")
    assert [folder.as_posix() for folder in wiring.wired_items(tmp_path)] == [
        "aws/blueprints/web", "aws/modules/checked", "aws/modules/typo", "aws/solutions/api",
        "aws/solutions/boundary"]


def test_wiring_runs_in_a_catalog_without_an_edit(tmp_path):
    """This repo's own test files, on the stub: one run of the item serves both tests."""
    stubs.write_wired(tmp_path)
    (tmp_path / "aws/solutions/thing/tests/wiring.yaml").write_text(_BOTH.replace("14", "15"))
    done = run_chain_tests(tmp_path, "tests/test_wiring.py", "tests/test_items.py::test_item")
    assert done.returncode == 1, done.stdout + done.stderr
    assert "FAILED tests/test_wiring.py::test_wiring[aws/solutions/thing]" in done.stdout
    assert "PASSED tests/test_items.py::test_item[aws/solutions/thing]" in done.stdout
    assert "input.days: wanted 15, found 14" in done.stdout


# ---- the catalog's items and the company ----

def test_items_are_found_in_the_folders(tmp_path):
    assert harness.item_folders(tmp_path) == []
    stubs.write_catalog(tmp_path, ["gcp"])
    (tmp_path / "gcp" / "modules" / "names").mkdir(parents=True)  # no item.yaml yet
    assert [folder.as_posix() for folder in harness.item_folders(tmp_path)] == [
        "gcp/modules/names", "gcp/solutions/account", "gcp/solutions/api-postgres",
        "gcp/solutions/boundary", "gcp/solutions/foundation"]
    assert harness.available_chains(tmp_path) == [("gcp", "new"), ("gcp", "existing")]
    assert harness.available_examples(tmp_path) == [("gcp", "api-postgres")]
    shutil.rmtree(tmp_path / "gcp" / "solutions" / "boundary")
    assert harness.available_chains(tmp_path) == harness.available_examples(tmp_path) == []


def test_tagged_copy_can_be_read_by_the_factory(tmp_path):
    catalog = stubs.write_catalog(tmp_path / "catalog", ["aws"])
    copy = tagged_copy(catalog, tmp_path / "copy")
    item = load_item(copy, "https://example.com/catalog.git", "aws/boundary", "0.1.0")
    assert (item.path, item.outputs) == ("aws/solutions/boundary", ("state", "deploy_identity"))
    assert (copy / "aws" / "mocks" / "aws.tfmock.hcl").is_file()


@pytest.mark.parametrize("start", ("new", "existing"))
@pytest.mark.parametrize("cloud", CLOUDS)
def test_company(cloud, start, company_for):
    company = company_for(cloud, start)
    assert (company["cloud"], company["starting_point"]) == (cloud, start)
    assert ("parent_id" in company["org"]) == (start == "existing")
    boundary = expand_request(company, harness.request_for(company), today=harness.TODAY)[0]
    assert boundary.id == "acme-orders-dev"
    assert len(boundary.network["subnets"]) == 2
    if cloud == "azure":
        assert [subnet.split("/")[-1] for subnet in boundary.network["subnets"]] == [
            "apps", "containers"]


# ---- the chain tests, as they will run once a cloud has items ----

def run_chain_tests(catalog: Path, *args) -> subprocess.CompletedProcess:
    """Run this repo's own chain tests, unchanged, inside another catalog."""
    here = Path(__file__).parent
    shutil.copytree(here, catalog / "tests", ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copy(here.parent / "pyproject.toml", catalog)
    env = {**os.environ, "CLOUD_FACTORY_SRC": str(harness.FACTORY_SRC),
           "TF_PLUGIN_CACHE_DIR": harness.terraform_environment(True)["TF_PLUGIN_CACHE_DIR"]}
    return subprocess.run(
        [sys.executable, "-m", "pytest", "-q", "-rA", "-p", "no:cacheprovider",
         "tests/test_chain.py", "tests/test_items.py::test_catalog_check", *args],
        cwd=catalog, env=env, capture_output=True, text=True)


def clouds_on_stubs(catalog: Path = harness.CATALOG) -> list[str]:
    """The clouds whose chain does not run on real items yet."""
    real = {cloud for cloud, _ in harness.available_chains(catalog)}
    return [cloud for cloud in CLOUDS if cloud not in real]


def test_a_cloud_with_a_real_boundary_needs_no_stubs(tmp_path):
    stubs.write_catalog(tmp_path, ["aws"])
    assert clouds_on_stubs(tmp_path) == ["azure", "gcp"]


@pytest.mark.parametrize("cloud", clouds_on_stubs())
def test_a_cloud_joins_without_an_edit(cloud, stub_runs):
    done = stub_runs[cloud].result()
    assert done.returncode == 0, done.stdout + done.stderr
    expected = [f"test_chain[{cloud}-new]",
                f"test_example_runs_from_the_handoff[{cloud}-api-postgres]",
                f"test_same_item_twice[{cloud}-api-postgres]",
                f"test_roots_are_deterministic[{cloud}]",
                "test_catalog_check"]
    if cloud == "azure":
        expected.append("test_chain_with_a_supplied_subscription[azure]")
    if cloud == "gcp":
        expected += ["test_chain[gcp-existing]", "test_item[gcp/modules/sample]"]
    passed = {line.partition("::")[2] for line in done.stdout.splitlines()
              if line.startswith("PASSED")}
    assert passed == set(expected)


def test_the_chain_tests_find_faults(stub_runs):
    """An item that ignores `name`, has clashes no name shows and an output that is always null."""
    done = stub_runs["faulty"].result()
    assert done.returncode == 1, done.stdout + done.stderr
    assert "2 failed" in done.stdout
    assert "assert ['url'] == []" in done.stdout
    assert "gcp/names.yaml" in done.stdout
    assert "If it has no name, put the name in its description." in done.stdout
    both = "module.one.{0}.this, module.two.{0}.this"
    for problem in ("account_id acme-orders-dev-fixed: " + both.format("google_service_account"),
                    "role_id ordersReader: " + both.format("google_project_iam_custom_role"),
                    "the same settings: " + both.format("google_compute_project_metadata_item")):
        assert problem in done.stdout
    for harmless in ("google_project_service", "google_project_iam_member"):
        assert harmless not in done.stdout


def test_the_chain_tests_want_an_admin_role_on_aws(stub_runs):
    done = stub_runs["no-admin-role"].result()
    assert done.returncode == 1, done.stdout + done.stderr
    assert "1 failed" in done.stdout
    assert "assert ('admin_role' in {" in done.stdout


_RUN_OF = {"test_the_chain_tests_find_faults": "faulty",
           "test_the_chain_tests_want_an_admin_role_on_aws": "no-admin-role"}


@pytest.fixture(scope="module")
def stub_runs(request, tmp_path_factory):
    """The chain tests on the stubs of each cloud a selected test needs, all at the same time. To
    save time only gcp, whose provider is the smallest, runs both starting points."""
    def run(name, cloud, *args):
        catalog = stubs.write_catalog(tmp_path_factory.mktemp(name), [cloud])
        if name == "faulty":
            stubs.write_api(catalog, cloud, resource_name="fixed", outputs={"url": None},
                            more=stubs.CLASHES)
        if name == "no-admin-role":
            stubs.write_account(catalog, cloud, admin_role=None)
        if name == "gcp":
            # The stubs have no Terraform tests of their own, so add an item that has.
            stubs.write_item(catalog, "gcp/modules/sample", (), {"email": None})
            (catalog / "gcp/modules/sample/main.tf.json").unlink()
            shutil.copytree(SAMPLE_ITEM, catalog / "gcp/modules/sample", dirs_exist_ok=True)
            shutil.copy(SAMPLE / "gcp/mocks/google.tfmock.hcl", catalog / "gcp/mocks")
        return pool.submit(run_chain_tests, catalog, *args)

    runs = {"azure": ("azure", "-k", "not existing"),
            "aws": ("aws", "-k", "not existing"),
            "gcp": ("gcp", "tests/test_items.py::test_item[gcp/modules/sample]"),
            "faulty": ("gcp", "-k", "example or twice"),
            "no-admin-role": ("aws", "-k", "aws-new")}
    needed = {_RUN_OF.get(item.name) or item.callspec.params["cloud"]
              for item in request.session.items if "stub_runs" in item.fixturenames}
    with ThreadPoolExecutor() as pool:
        yield {name: run(name, *runs[name]) for name in runs if name in needed}

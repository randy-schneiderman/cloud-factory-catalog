"""Tests of the harness itself, on `sample_item` and on a catalog of stubs."""
import dataclasses
import json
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
import test_protection as protection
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


@pytest.mark.parametrize("change,allowed", (
    ({}, True),
    ({"members": ["group:a@b.example"]}, False),
    ({"members": None}, False),
    ({"role": "roles/storage.objectViewer"}, False),
))
def test_only_emptying_the_legacy_bucket_roles_may_replace_access(tmp_path, change, allowed):
    kind = "google_storage_bucket_iam_binding"
    empty = {"bucket": "files", "role": "roles/storage.legacyObjectReader", "members": []}
    problems = clashes(tmp_path, kind, empty, {**empty, **change})
    assert problems == ([] if allowed else [
        f"module.two.{kind}.this: takes away access that others were given; use "
        "google_storage_bucket_iam_member"])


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
    return catalog, run_item(stubs.write_wired(catalog), wiring=True)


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
  absent: [module.store.terraform_data.extra, module.store.data.terraform_remote_state.none]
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
    ("- run: gone\n  absent: [a.b]", ("there is no run gone", "nothing, planned, refreshed, targeted, twice, wired")),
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
     ("module.stor.terraform_data.this: there is no module call module.stor;",
      "module.names, module.queue, module.store")),
    ("- run: without_queue\n  absent: [module.queue.terraform_data.this]",
     ("module.queue is overridden in this run",)),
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
    ("- run: wired\n  absent: [module.store.terraform_data.extra]\n",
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


def test_wiring_takes_document_markers(wired):
    assert wiring_problems(wired, "# wiring\n--- # one document\n" + _BOTH + "...\n") == []


_NESTED = Path("aws/solutions/nested")
_INNER = 'module.outer["a"].module.inner.terraform_data.this[0]'
_ON = f"""\
- run: enabled
  expect:
    '{_INNER}': {{input: queue}}
    module.off[0].terraform_data.this[0]: {{input: queue}}
"""


@pytest.fixture(scope="module")
def nested(tmp_path_factory):
    catalog = tmp_path_factory.mktemp("nested")
    return catalog, run_item(stubs.write_nested(catalog), wiring=True)


def nested_problems(nested, text: str) -> list[str]:
    catalog, done = nested
    (catalog / _NESTED / "tests" / "wiring.yaml").write_text(text)
    return wiring.wiring_problems(_NESTED, done, catalog)


@pytest.mark.parametrize("run,address", (
    ("wired", "module.off"),  # its count is 0
    ("wired", "module.off[0]"),
    ("wired", 'module.outer["b"]'),
    ("wired", 'module.outer["a"].terraform_data.spare'),
    ("no_off", "module.outer.terraform_data.spare"),
))
def test_wiring_takes_what_is_really_absent(nested, run, address):
    assert nested_problems(nested, _ON + f"- run: {run}\n  absent: ['{address}']\n") == []


@pytest.mark.parametrize("run,address,words", (
    ("wired", "module.of", "there is no module call module.of;"),
    ("wired", 'module.outer["a"].module.inne', "there is no module call module.outer.module.inne;"),
    ("wired", "module.outer.module.inne.terraform_data.this",
     "there is no module call module.outer.module.inne;"),
    ("wired", _INNER, "must be absent"),
    ("wired", "module.outer.terraform_data.plain", "must be absent"),
    ("wired", "module.outer.module.inner.terraform_data.this", "must be absent"),
    ("wired", "module.outer[0]",
     "module.outer has no such index; the run has it with a string key"),
    ("wired", 'module.outer["a"].module.inner[0]', "module.outer.module.inner has no such index"),
    ("wired", 'module.outer["a"].terraform_data.plain[0]',
     "module.outer.terraform_data.plain has no such index; the run has it without one"),
    ("wired", 'module.outer["a"].module.inner.terraform_data.this["x"]',
     "has no such index; the run has it with a number"),
    ("wired", "module.outer.terraform_data", "is not an address"),
    ("no_inner", "module.outer.module.inner",
     "module.outer.module.inner is overridden in this run"),
    ("no_inner", _INNER, "module.outer.module.inner is overridden in this run"),
    ("no_off", "module.off", "module.off is overridden in this run"),
    ("bare", 'module.outer["a"].terraform_data.plain', "module.outer is overridden in this run"),
))
def test_wiring_refuses_an_absent_address_that_shows_nothing(nested, run, address, words):
    problems = nested_problems(nested, _ON + f"- run: {run}\n  absent: ['{address}']\n")
    assert len(problems) == 1 and f"run {run}: " in problems[0] and words in problems[0], problems


@pytest.mark.parametrize("address,words", (
    ("module.store.terraform_data.thsi", "aws/modules/store declares no terraform_data.thsi"),
    ("module.store.terraform_dta.extra", "aws/modules/store declares no terraform_dta.extra"),
    ("module.store.data.terraform_data.extra",
     "aws/modules/store declares no data.terraform_data.extra"),
    ("modul.off", "aws/solutions/thing declares no modul.off"),
    ("terraform_data.gone", "aws/solutions/thing declares no terraform_data.gone"),
))
def test_wiring_refuses_an_absent_resource_that_no_module_declares(wired, address, words):
    wiring_problem(wired, _BOTH + f"- run: wired\n  absent: ['{address}']\n",
                   f"run wired: {address}: ", words)


@pytest.mark.parametrize("source,words", (
    ("../../../../elsewhere", "module.store is not of the catalog, so what it declares cannot "),
    ("../../modules/store", "main.tf.json: is not read here"),
))
def test_wiring_wants_a_module_it_can_read_for_absent(wired, tmp_path, source, words):
    catalog, done = wired
    copy = tmp_path / "catalog"
    shutil.copytree(catalog, copy)
    (copy / "aws/modules/store/main.tf.json").write_text("{}")
    (copy / _THING / "tests/wiring.yaml").write_text(
        _BOTH + "- run: wired\n  absent: [module.store.terraform_data.extra]\n")
    done = dataclasses.replace(done, modules={**done.modules, "store": source})
    problems = [p for p in wiring.wiring_problems(_THING, done, copy) if "terraform_data.ex" in p]
    assert len(problems) == 1 and words in problems[0], problems


@pytest.mark.parametrize("run,why", (
    ("nothing", "shows no resources"),
    ("targeted", "has plan_options target"),
    ("refreshed", "is refresh-only"),
))
def test_wiring_refuses_a_run_that_cannot_show_absence(wired, run, why):
    wiring_problem(wired, _BOTH + f"- run: {run}\n  absent: [module.store.terraform_data.extra]\n",
                   f"run {run}: absent: the run {why}, so it cannot show that anything is absent")


def test_wiring_follows_a_wrapper_to_the_modules_behind_it(nested):
    problems = nested_problems(nested, "- run: wired\n  expect:\n    "
                               'module.outer["a"].terraform_data.plain: {input: plain}\n')
    assert [problem.partition("expect names nothing in ")[2] for problem in problems] == [
        "module.off, which is called from aws/modules/queue",
        "module.outer.module.inner, which is called from aws/modules/queue"], problems


def test_run_item_keeps_no_more_than_the_wiring_test_reads(wired):
    _, done = wired
    assert [field.name for field in dataclasses.fields(done)] == ["runs", "modules"]
    assert sorted(done.runs) == ["nothing", "planned", "refreshed", "targeted", "twice", "wired",
                                 "without_queue"]
    ((file, resources),) = done.runs["wired"]
    assert file == "tests/thing.tftest.hcl"
    values, sensitive, unknown = resources["module.queue.terraform_data.this[0]"]
    assert (values["input"], unknown) == ("queue", {})
    for noise in ("provider_schemas", "resource_schemas", "@message"):
        assert noise not in repr(done)


def test_run_item_prints_no_plan_or_state_unless_asked(nested, tmp_path):
    stubs.write_nested(tmp_path)
    done = run_item(tmp_path / _NESTED)
    assert done.runs is None
    assert done.modules == nested[1].modules
    assert sorted(done.modules) == ["off", "outer", "outer.inner"]


def test_run_item_wants_the_list_of_module_calls(tmp_path):
    item = stubs.write_nested(tmp_path / "catalog")
    with pytest.raises(TerraformError, match="modules.json: is missing"):
        harness._module_calls(tmp_path / "no-data", item)
    (item / "main.tf").write_text('/* module "gone" {} */\n# module "gone" {}\n')
    assert harness._module_calls(tmp_path / "no-data", item) == {}


def _verbose(kind: str, **content) -> str:
    return json.dumps({"type": kind, "@testfile": "tests/a.tftest.hcl", "@testrun": "a",
                       kind: content})


@pytest.mark.parametrize("line,words", (
    (_verbose("test_state", state_format_version="2.0"), "format 2.0"),
    (_verbose("test_plan", plan_format_version="2.0"), "format 2.0"),
    (_verbose("test_state", root_module={}), "format None"),
    (_verbose("test_state", state_format_version="1.0", root_module={"resources": [
        {"address": "a.b", "values": {}}]}), "sensitive_values"),
    (_verbose("test_plan", plan_format_version="1.2", resource_changes=[
        {"address": "a.b", "change": {"after": {}}}]), "after_sensitive"),
))
def test_run_item_refuses_output_it_cannot_read(line, words):
    with pytest.raises(TerraformError, match=words):
        harness._read_test([line])


def test_a_failed_run_never_prints_the_state():
    lines = [_verbose("test_state", state_format_version="1.0", root_module={"resources": [
        {"address": "a.b", "values": {"password": "hunter2"}, "sensitive_values": {}}]}),
        json.dumps({"type": "test_run", "@message": '"a"... fail'})]
    _, diagnostics, said, _ = harness._read_test(lines)
    with pytest.raises(TerraformError) as caught:
        harness._raise_if_failed(1, diagnostics, said, "it broke")
    assert caught.value.problems == ['"a"... fail\nit broke']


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


@pytest.mark.parametrize("name", ("lax", "claims-null"))
def test_the_chain_tests_want_public_ip_enforced(name, stub_runs):
    done = stub_runs[name].result()
    assert done.returncode == 1, done.stdout + done.stderr
    assert "1 failed" in done.stdout
    assert "enforced_by" in done.stdout


_RUN_OF = {"test_the_chain_tests_find_faults": "faulty",
           "test_the_chain_tests_want_an_admin_role_on_aws": "no-admin-role"}


# What a faulty account says of the guardrails: public_ip left to the pipeline, or one unsaid.
_ENFORCED_BY = {
    "lax": '${{for name in keys(var.guardrails) : name => name == "public_ip" ? "pipeline" : "cloud"}}',
    "claims-null": '${{for name in keys(var.guardrails) : name => name == "audit_logs" ? null : "cloud"}}',
}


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
        if name in _ENFORCED_BY:
            stubs.write_account(catalog, cloud, "arn:aws:iam::222233334444:role/FactoryAdmin",
                                _ENFORCED_BY[name])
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
            "no-admin-role": ("aws", "-k", "aws-new"),
            "lax": ("aws", "-k", "aws-new"),
            "claims-null": ("aws", "-k", "aws-new")}
    needed = {_RUN_OF.get(item.name) or item.callspec.params.get("cloud")
              or item.callspec.params["name"]
              for item in request.session.items if "stub_runs" in item.fixturenames}
    with ThreadPoolExecutor() as pool:
        yield {name: run(name, *runs[name]) for name in runs if name in needed}


# ---- what Terraform's tests cannot see: test_protection.py ----

_ITEM = "aws/modules/thing"

_GUARDED = """\
# A comment may hold a brace } or a quote " and change nothing.
/* lifecycle {
     prevent_destroy = true
   } */
locals {
  base = terraform_data.first.id // }
  text = <<-EOT
    resource "a" "b" { ${local.base} }
    $${terraform_data.not_a_reference.id}
  EOT
}

resource "terraform_data" "first" {
  input = "a } b ${"{"} $${c} %%{d}"
}

resource "terraform_data" "kept" {
  input = local.text

  lifecycle {
    prevent_destroy       = true
    create_before_destroy = true
  }
}

resource "terraform_data" "last" {
  for_each = toset(["a"])
  input    = "%{for x in [terraform_data.kept.id]}${x}%{endfor}"
}
"""


_IGNORING = _GUARDED.replace("""create_before_destroy = true
""", """create_before_destroy = true
    ignore_changes        = [input, triggers_replace["a.b"]]
""")
_IGNORED = """ignore_changes: {terraform_data.kept: [input, 'triggers_replace["a.b"]']}"""


def protection_problems(tmp_path, rules: str, main_tf: str = _GUARDED, path: str = _ITEM,
                        files: dict | None = None):
    """`files` are more files of the item, by their path inside it."""
    catalog = tmp_path / "catalog"
    shutil.rmtree(catalog, ignore_errors=True)
    folder = stubs.write_protected(catalog, path, main_tf, rules)
    for name, content in (files or {}).items():
        (folder / name).parent.mkdir(parents=True, exist_ok=True)
        (folder / name).write_text(content)
    return protection.static_problems(Path(path), catalog)


def one_problem(tmp_path, rules, *words, **item):
    problems = protection_problems(tmp_path, rules, **item)
    assert len(problems) == 1, problems
    assert problems[0].startswith(f"{item.get('path', _ITEM)}/tests/protection.yaml: ")
    for word in words:
        assert word in problems[0]


def test_protections_that_hold_are_no_problem(tmp_path):
    assert protection_problems(tmp_path, """
prevent_destroy: [terraform_data.kept]
create_before_destroy: [terraform_data.kept]
no_create_before_destroy: [terraform_data.last]
depends_on: {terraform_data.last: [terraform_data.kept, terraform_data.first]}
reads_only: {terraform_data.last: {terraform_data.kept: [id]}}
""" + _IGNORED, _IGNORING) == []


@pytest.mark.parametrize("setting", (
    "", "prevent_destroy = false", "prevent_destroy = var.keep", "# prevent_destroy = true"))
def test_prevent_destroy_must_be_a_literal_true(tmp_path, setting):
    one_problem(tmp_path, "prevent_destroy: [terraform_data.kept]",
                "prevent_destroy", "terraform_data.kept",
                main_tf=_GUARDED.replace("prevent_destroy       = true\n", setting + "\n"))


def test_prevent_destroy_outside_lifecycle_does_not_count(tmp_path):
    main_tf = 'resource "a_b" "c" {\n  prevent_destroy = true\n}\n'
    one_problem(tmp_path, "prevent_destroy: [a_b.c]", "a_b.c", main_tf=main_tf)


def test_create_before_destroy_must_be_set(tmp_path):
    one_problem(tmp_path, "create_before_destroy: [terraform_data.first]",
                "create_before_destroy", "terraform_data.first")


@pytest.mark.parametrize("address", ("terraform_data.kept", "terraform_data.first"))
def test_create_before_destroy_must_not_be_set(tmp_path, address):
    # On `first` it comes from `kept`: Terraform extends it to all that a resource depends on.
    one_problem(tmp_path, f"no_create_before_destroy: [{address}]",
                "no_create_before_destroy", address, "terraform_data.kept")


@pytest.mark.parametrize("written,wrong", (
    ("[a_b.d, a_b.e]", None),
    ("[a_b.d]", "a_b.c must be replaced with a_b.e"),
    ("[a_b.d, a_b.e, a_b.f]", "a_b.c is replaced with a_b.f, which is not declared here"),
))
def test_what_a_resource_is_replaced_with_must_be_as_declared(tmp_path, written, wrong):
    main_tf = (f'resource "a_b" "c" {{\n  lifecycle {{\n    replace_triggered_by = {written}\n  }}\n}}\n'
               + "".join(f'resource "a_b" "{name}" {{\n}}\n' for name in "def"))
    problems = protection_problems(
        tmp_path, "replace_triggered_by: {a_b.c: [a_b.e, a_b.d]}", main_tf)
    assert [problem.partition(": replace_triggered_by: ")[2] for problem in problems] == (
        [wrong] if wrong else [])


def test_what_is_replaced_with_another_must_exist(tmp_path):
    one_problem(tmp_path, "replace_triggered_by: {terraform_data.gone: [terraform_data.kept]}",
                "replace_triggered_by", "terraform_data.gone")


def test_a_declared_ignore_changes_must_be_there(tmp_path):
    one_problem(tmp_path, "ignore_changes: {terraform_data.first: [input]}",
                "ignore_changes", "terraform_data.first", "input")
    problems = protection_problems(tmp_path, "ignore_changes: {terraform_data.kept: [output]}",
                                   _IGNORING)
    assert sorted(problem.split(": ", 2)[2] for problem in problems) == [
        "terraform_data.kept ignores changes of input, triggers_replace[a.b], which is not "
        "declared here",
        "terraform_data.kept must ignore changes of output"]


@pytest.mark.parametrize("rules", (
    "prevent_destroy: [terraform_data.kept]",
    "ignore_changes: {terraform_data.kept: [input]}",
))
def test_an_undeclared_ignore_changes_is_found(tmp_path, rules):
    problems = protection_problems(tmp_path, rules, _IGNORING)
    assert problems and all(": ignore_changes: terraform_data.kept ignores changes of " in problem
                            for problem in problems), problems
    assert any("triggers_replace[a.b]" in problem for problem in problems)


@pytest.mark.parametrize("ignored,declared,holds", (
    ("all", "[all]", True),
    ("all", "[input]", False),
    ("[input]", "[all]", False),
    ("[]", None, True),
))
def test_ignoring_all_is_declared_as_all(tmp_path, ignored, declared, holds):
    main_tf = f'resource "a_b" "c" {{\n  lifecycle {{\n    ignore_changes = {ignored}\n  }}\n}}\n'
    rules = "resources: [a_b.c]" + (f"\nignore_changes: {{a_b.c: {declared}}}" if declared else "")
    assert (protection_problems(tmp_path, rules, main_tf) == []) is holds


@pytest.mark.parametrize("source,target", (
    ("terraform_data.first", "terraform_data.kept"),
    ("terraform_data.kept", "terraform_data.last"),
))
def test_a_missing_dependency_is_found(tmp_path, source, target):
    one_problem(tmp_path, f"depends_on: {{{source}: [{target}]}}", "depends_on", source, target)


@pytest.mark.parametrize("line,problem", (
    ("depends_on = [var.admin]", None),
    ("name = var.admin", "a_b.c must have var.admin in its own depends_on"),
    ("depends_on = [var.other]", "a_b.c must have var.admin in its own depends_on"),
))
def test_a_resource_can_wait_for_what_a_variable_comes_from(tmp_path, line, problem):
    main_tf = (f'variable "admin" {{\n}}\nvariable "other" {{\n}}\nresource "a_b" "c" {{\n  {line}\n}}\n')
    problems = protection_problems(tmp_path, "depends_on: {a_b.c: [var.admin]}", main_tf)
    assert [found.partition(": depends_on: ")[2] for found in problems] == (
        [problem] if problem else [])


def test_a_variable_to_wait_for_must_exist(tmp_path):
    one_problem(tmp_path, "depends_on: {terraform_data.last: [var.gone]}", "depends_on",
                "no variable var.gone")


_MODULES = """\
resource "a_b" "first" {}

module "waits" {
  source     = "./waits"
  depends_on = [a_b.first]
}

module "is_given" {
  source = "./given"
  name   = a_b.first.id
}

resource "a_b" "after" {
  name = module.waits.name
}

resource "a_b" "beside" {
  name = module.is_given.name
}

resource "a_b" "behind" {
  depends_on = [module.is_given]
}
"""


def test_a_dependency_through_a_module(tmp_path):
    assert protection_problems(tmp_path, """
depends_on:
  a_b.after: [a_b.first]
  a_b.behind: [module.is_given]
  module.waits: [a_b.first]
""", _MODULES) == []
    # An output may not depend on what the module is given, nor the whole module be made first.
    one_problem(tmp_path, "depends_on: {a_b.beside: [a_b.first]}", "a_b.beside", main_tf=_MODULES)
    one_problem(tmp_path, "depends_on: {a_b.after: [module.waits]}", "module.waits",
                main_tf=_MODULES)


def test_create_before_destroy_can_come_through_a_module(tmp_path):
    # `made_from` may get the name it passes to the module's resources replaced first too.
    main_tf = _MODULES + ('resource "a_b" "made_from" {\n  name = module.is_given.name\n'
                          '  lifecycle {\n    create_before_destroy = true\n  }\n}\n')
    one_problem(tmp_path, "no_create_before_destroy: [a_b.first]", "a_b.made_from",
                main_tf=main_tf, files={"given/main.tf": "", "waits/main.tf": ""})


_READS = """\
resource "a_definition" "this" {
  for_each = var.policies
}

locals {
  shown = { for name, made in a_definition.this : name => made.display_name }
  ids   = a_definition.this["a"].id
}

resource "a_assignment" "this" {
  policy_id  = a_definition.this[each.key].id
  other      = one(a_definition.this[*].id)
  name       = %s
  depends_on = [a_definition.this]
}
"""
_READS_ONLY_ID = "reads_only: {a_assignment.this: {a_definition.this: [id]}}"


def test_reading_only_the_id_is_fine(tmp_path):
    assert protection_problems(tmp_path, _READS_ONLY_ID, _READS % "local.ids") == []


@pytest.mark.parametrize("value,read", (
    ("a_definition.this[each.key].description", "description"),
    ('"x-${a_definition.this["a"].name}"', "name"),
    ("local.shown[each.key]", "local.shown"),
    ("jsonencode(a_definition.this)", "the whole"),
))
def test_reading_anything_else_is_found(tmp_path, value, read):
    one_problem(tmp_path, _READS_ONLY_ID, "reads_only", "a_definition.this", read,
                main_tf=_READS % value)


@pytest.mark.parametrize("rules,words", (
    ("prevent_destory: [a_b.c]", ("prevent_destory",)),
    ("prevent_destroy: terraform_data.kept", ("prevent_destroy",)),
    ("prevent_destroy: [terraform_data.gone]", ("prevent_destroy", "terraform_data.gone")),
    ("prevent_destroy: ['terraform_data.kept[0]']", ("prevent_destroy", "kept[0]")),
    ("prevent_destroy: [local.base]", ("prevent_destroy", "local.base")),
    ("depends_on: {terraform_data.last: [terraform_data.gone]}",
     ("depends_on", "terraform_data.gone")),
    ("depends_on: {terraform_data.gone: [terraform_data.first]}",
     ("depends_on", "terraform_data.gone")),
    ("depends_on: [terraform_data.first]", ("depends_on",)),
    ("reads_only: {terraform_data.last: [id]}", ("reads_only",)),
    ("reads_only: {terraform_data.last: {terraform_data.gone: [id]}}",
     ("reads_only", "terraform_data.gone")),
    ("refusals: [{set: {a: 1}}]", ("refusals", "says")),
    ("refusals: [{set: {a: 1}, says: []}]", ("refusals", "says")),
    ("refusals: [{set: {a: 1}, says: [x], and: 1}]", ("refusals", "and")),
    ("[prevent_destroy]", ("protection.yaml",)),
    ("", ("protection.yaml",)),
))
def test_a_wrong_protection_file_is_refused(tmp_path, rules, words):
    one_problem(tmp_path, rules, *words)


@pytest.mark.parametrize("item", ("foundation", "account", "boundary"))
def test_the_factorys_items_must_protect_something(tmp_path, item):
    path = f"gcp/solutions/{item}"
    stubs.write_protected(tmp_path, path)
    stubs.write_protected(tmp_path, "gcp/solutions/other")
    assert [folder.as_posix() for folder in protection.protected_items(tmp_path)] == [path]
    assert protection.static_problems(Path(path), tmp_path) == [
        f"{path}/tests/protection.yaml: is missing; {item} must list its resources and what has "
        "prevent_destroy"]
    file = tmp_path / path / "tests" / "protection.yaml"
    for rules, key in (("resources: [terraform_data.this]\n", "prevent_destroy"),
                       ("prevent_destroy: [terraform_data.this]\n", "resources")):
        file.write_text(rules)
        assert protection.static_problems(Path(path), tmp_path) == [
            f"{path}/tests/protection.yaml: {key}: {item} must have it"]
    file.write_text("resources: [terraform_data.this]\nprevent_destroy: [terraform_data.this]\n")
    assert protection.static_problems(Path(path), tmp_path) == []


@pytest.mark.parametrize("main_tf", (
    'resourse "a_b" "c" {}\n',
    'resource "a_b" "c" {\n  name = "open\n}\n',
    'resource "a_b" "c" {\n',
    'resource "a_b" "c" {}\n}\n',
    'locals {\n  a = <<EOT\nno end\n}\n',
    'locals {\n  a = `b`\n}\n',
    '/* never closed\n',
    'name = "outside a block"\n',
))
def test_terraform_that_cannot_be_read_fails(tmp_path, main_tf):
    with pytest.raises(protection.UnreadableTerraform, match="main.tf:[0-9]+: "):
        protection_problems(tmp_path, "prevent_destroy: [a_b.c]", main_tf)


@pytest.mark.parametrize("name", ("more.tf.json", "override.tf", "main_override.tf"))
def test_files_that_are_not_read_fail(tmp_path, name):
    folder = stubs.write_protected(tmp_path, _ITEM, protection="prevent_destroy: [a_b.c]\n")
    (folder / name).write_text("{}")
    with pytest.raises(protection.UnreadableTerraform, match=name):
        protection.static_problems(Path(_ITEM), tmp_path)


def _refusals(set_: str, says: str) -> str:
    return f"refusals:\n  - set: {set_}\n    says: {says}\n"


_NOWHERE = "{policies: [{name: 'a ${b} %{c}', place: nowhere, document: '{}'}]}"


def refusal_problems(tmp_path, rules, path=_ITEM, main_tf=stubs.PROTECTED):
    stubs.write_protected(tmp_path / "catalog", path, main_tf, rules)
    return protection.refusal_problems(Path(path), tmp_path / "work", tmp_path / "catalog")


def test_refusals_are_planned(tmp_path):
    rules = "refusals:\n" + "".join(
        f"  - set: {set_}\n    says: {says}\n" for set_, says in (
            (_NOWHERE, "[workloads/prod, hierarchy]"),       # holds
            (_NOWHERE, "[workloads/prod, subscription]"),    # a word is missing
            ("{policies: []}", "[workloads/prod]"),          # not refused
            ("{policies: nowhere}", "[policies]"),           # an error, but no refusal
            (_NOWHERE, "[main.tf]"),                         # not part of the message
            ("{polices: []}", "[workloads/prod]")))          # no such variable
    problems = refusal_problems(tmp_path, rules)
    assert [problem.split(": ")[1] for problem in problems] == [
        "refusals[5]", "refusals[1]", "refusals[2]", "refusals[3]", "refusals[4]"]
    assert "polices" in problems[0]
    assert "subscription" in problems[1] and "such as workloads/prod" in problems[1]
    assert "not refused" in problems[2]


def test_a_refusal_needs_only_what_it_changes_on_a_foundation(tmp_path):
    # The base is what the factory's own root gives the item.
    main_tf = stubs.PROTECTED + "".join(
        f'variable "{name}" {{\n  type = any\n}}\n'
        for name in ("company", "starting_point", "org", "hierarchy", "tags"))
    rules = ("resources: [terraform_data.this]\nprevent_destroy: [terraform_data.this]\n"
             + _refusals(_NOWHERE, "[workloads/prod]"))
    path = "aws/solutions/foundation"
    # The test company approves each item at its version.
    (tmp_path / "catalog" / path).mkdir(parents=True)
    (tmp_path / "catalog" / path / "item.yaml").write_text("version: 0.1.0\n")
    assert refusal_problems(tmp_path, rules, path, main_tf) == []


@pytest.mark.parametrize("item,asked", (("boundary", ("_root", "boundary")),
                                        ("api", ("_app_root", "api"))))
def test_refusals_of_later_items_start_from_the_chain(tmp_path, item, asked):
    for name in ("boundary", "api"):
        (tmp_path / "gcp" / "solutions" / name / "tests").mkdir(parents=True)
        (tmp_path / "gcp" / "solutions" / name / "item.yaml").write_text("version: 0.1.0\n")
    (tmp_path / "gcp/solutions/api/tests/example.yaml").write_text("image: an/image\n")
    calls = []
    inputs = {"source": "x", "tags": {"a": "$${b} %%{c}"}}

    class Built:
        def _root(self, step):
            calls.append(("_root", step))
            return {"module": {step: inputs}}

        def _app_root(self, uses):
            calls.append(("_app_root", uses[0]["solution"].partition("/")[2]))
            return {"module": {uses[0]["name"]: inputs}}

    folder = Path("gcp/solutions") / item
    assert protection._base(folder, tmp_path, lambda cloud: Built()) == {"tags": {"a": "${b} %{c}"}}
    assert calls == [asked]


# ---- what a module call, a base, an empty entry or a misnamed file would hide ----

_CALLS = """\
resource "a_b" "first" {}

module "given" {
  source = "%s"
  name   = a_b.first.id
}

module "apart" {
  source = "hashicorp/thing/aws"
}
"""
_NOT_FIRST = "no_create_before_destroy: [a_b.first]"
_REPLACING = 'resource "a_b" "inner" {\n  lifecycle {\n    create_before_destroy = true\n  }\n}\n'
_DEEPER = {"given/main.tf": 'module "deeper" {\n  source = "../deeper"\n}\n'}


def test_a_called_module_must_not_replace_first(tmp_path):
    assert protection_problems(tmp_path, _NOT_FIRST, _CALLS % "./given", files={
        **_DEEPER, "deeper/main.tf": 'resource "a_b" "inner" {}\n'}) == []
    one_problem(tmp_path, _NOT_FIRST, "module.given", "a_b.inner", main_tf=_CALLS % "./given",
                files={"given/main.tf": _REPLACING})
    one_problem(tmp_path, _NOT_FIRST, "module.deeper", "a_b.inner", main_tf=_CALLS % "./given",
                files={**_DEEPER, "deeper/main.tf": _REPLACING})


@pytest.mark.parametrize("source", (
    "hashicorp/thing/aws", "git::https://example.com/a.git//b", "/opt/thing", "./gone"))
def test_a_called_module_that_cannot_be_read_fails(tmp_path, source):
    one_problem(tmp_path, _NOT_FIRST, "module.given", source, main_tf=_CALLS % source)


_HANDED = """\
resource "a_definition" "this" {}

locals {
  shown = a_definition.this.display_name
}

module "names" {
  source = "./names"
  %s
}

resource "a_assignment" "this" {
  policy_id  = a_definition.this.id
  name       = module.names.value
  depends_on = [module.names]
}
"""


@pytest.mark.parametrize("argument,read", (
    ("name = a_definition.this.display_name", "display_name"),
    ("name = local.shown", "display_name"),
    ("for_each = a_definition.this", "the whole"),
))
def test_reading_through_a_module_is_found(tmp_path, argument, read):
    one_problem(tmp_path, _READS_ONLY_ID, "reads_only", read, "a_definition.this",
                main_tf=_HANDED % argument)


def test_giving_a_module_the_id_is_fine(tmp_path):
    assert protection_problems(tmp_path, _READS_ONLY_ID, _HANDED % "name = a_definition.this.id") == []


def test_an_entry_the_base_already_meets_is_refused(tmp_path):
    main_tf = stubs.PROTECTED + "".join(
        f'variable "{name}" {{\n  type = any\n}}\n'
        for name in ("starting_point", "org", "hierarchy", "tags")) + (
        'variable "company" {\n  type = string\n  validation {\n'
        '    condition     = var.company != "acme"\n'
        '    error_message = "The company may not be acme."\n  }\n}\n')
    path = "aws/solutions/foundation"
    (tmp_path / "catalog" / path).mkdir(parents=True)
    (tmp_path / "catalog" / path / "item.yaml").write_text("version: 0.1.0\n")
    rules = ("resources: [terraform_data.this]\nprevent_destroy: [terraform_data.this]\n"
             + _refusals("{policies: []}", "[may not be acme]")
             + f"  - set: {_NOWHERE}\n    says: [workloads/prod]\n")
    problems = refusal_problems(tmp_path, rules, path, main_tf)
    assert len(problems) == 1, problems
    assert "refusals[0]" in problems[0] and "already" in problems[0]


@pytest.mark.parametrize("rules,key", (
    ("{}", "the file"),
    ("resources: []", "resources"),
    ("prevent_destroy: []", "prevent_destroy"),
    ("create_before_destroy: []", "create_before_destroy"),
    ("no_create_before_destroy: []", "no_create_before_destroy"),
    ("ignore_changes: {}", "ignore_changes"),
    ("ignore_changes: {terraform_data.kept: []}", "ignore_changes"),
    ("depends_on: {}", "depends_on"),
    ("depends_on: {terraform_data.last: []}", "depends_on"),
    ("reads_only: {}", "reads_only"),
    ("reads_only: {terraform_data.last: {}}", "reads_only"),
    ("reads_only: {terraform_data.last: {terraform_data.kept: []}}", "reads_only"),
    ("refusals: []", "refusals"),
    ("refusals: [{set: {}, says: [x]}]", "refusals.0.set"),
))
def test_an_empty_declaration_is_refused(tmp_path, rules, key):
    one_problem(tmp_path, rules, f"protection.yaml: {key}")


@pytest.mark.parametrize("name", (
    "tests/protection.yml", "tests/protection.json", "protection.yaml", "protection.yml"))
def test_a_misnamed_protection_file_is_refused(tmp_path, name):
    for rules in (None, "prevent_destroy: [terraform_data.this]\n"):
        shutil.rmtree(tmp_path / "aws", ignore_errors=True)
        folder = stubs.write_protected(tmp_path, _ITEM, protection=rules)
        (folder / name).write_text("prevent_destroy: [a_b.c]\n")
        assert [item.as_posix() for item in protection.protected_items(tmp_path)] == [_ITEM]
        assert protection.static_problems(Path(_ITEM), tmp_path) == [
            f"{_ITEM}/{name}: is not read; the file is tests/protection.yaml"]


def test_hidden_terraform_files_are_skipped(tmp_path):
    assert protection_problems(tmp_path, "prevent_destroy: [terraform_data.kept]", files={
        ".#main.tf": "not Terraform {", ".hidden.tf": 'resource "a_b" "c" {}\n'}) == []


_LISTED = """\
resource "a_b" "one" {}
resource "a_b" "two" {
  for_each = var.all
}
data "a_b" "read" {}
module "called" {
  source = "./called"
}
"""


def test_the_resources_are_listed_exactly(tmp_path):
    every = "a_b.one, a_b.two, module.called"
    assert protection_problems(tmp_path, f"resources: [{every}]", _LISTED) == []
    one_problem(tmp_path, "resources: [a_b.one, module.called]", "resources", "a_b.two",
                main_tf=_LISTED)
    one_problem(tmp_path, "resources: [a_b.one, a_b.two]", "resources", "module.called",
                main_tf=_LISTED)
    for extra in ("a_b.gone", "module.gone", "data.a_b.read"):
        one_problem(tmp_path, f"resources: [{every}, {extra}]", "resources", extra,
                    main_tf=_LISTED)


def test_an_item_can_be_checked_twice_at_once(tmp_path, monkeypatch):
    # As when two test files run side by side: the second check starts and ends during the first.
    catalog = tmp_path / "catalog"
    shutil.copytree(SAMPLE, catalog)
    folder = catalog / SAMPLE_ITEM.relative_to(SAMPLE)
    init, calls = harness._init, []

    def init_then_check_again(cwd, data_dir):
        init(cwd, data_dir)
        calls.append(cwd)
        if len(calls) == 1:
            harness.run_item(folder)

    monkeypatch.setattr(harness, "_init", init_then_check_again)
    harness.run_item(folder)
    assert len(calls) == 2
    assert not (folder / ".terraform.lock.hcl").exists()

"""Settings and outputs that are the same on every cloud, as `shared_settings.yaml` lists them.

An item that is not in the catalog yet is skipped. Run with `-rs` to see which.
"""
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

import pytest
from cloud_factory.catalog import check_catalog
from cloud_factory.documents import dump_yaml, load_yaml
from harness import (CATALOG, PROVIDERS, item_doc, item_folders, terraform_binary,
                     terraform_environment)

SHARED = load_yaml(CATALOG / "shared_settings.yaml")
_NO_DEFAULT = object()

each_item = pytest.mark.parametrize(
    "cloud, item", [pytest.param(cloud, item, id=f"{cloud}/{item}")
                    for cloud in PROVIDERS for item in SHARED])


def _find(cloud, item):
    """The item's folder, inside the catalog, and its item.yaml."""
    for folder in item_folders():
        if (folder.parts[0], folder.name) == (cloud, item) \
                and (CATALOG / folder / "item.yaml").is_file():
            return folder, item_doc(cloud, item)
    pytest.skip(f"{cloud}/{item} is not in the catalog yet")


def _text(value):
    """JSON, which unlike `==` tells false from 0."""
    return json.dumps(value, sort_keys=True)


def _report(cloud, item, problems):
    assert not problems, "\n" + "\n".join(f"{cloud}/{item}: {problem}" for problem in problems)


def test_file_matches_the_factory_rules(tmp_path):
    for item, shared in SHARED.items():
        folder = tmp_path / "aws" / f"{shared['tier']}s" / item
        folder.mkdir(parents=True)
        (folder / "item.yaml").write_text(dump_yaml({
            "schema": "catalog-item/v1", "item": f"aws/{item}", "tier": shared["tier"],
            "version": "0.1.0", "fits": "A stand-in", "needs_network": True, "uses": [],
            "outputs": shared["outputs"],
            "settings": {"type": "object", "additionalProperties": False,
                         "properties": shared["settings"], "required": shared["required"]},
        }), encoding="utf-8")
    check_catalog(tmp_path)


@each_item
def test_items_carry_the_shared_settings(cloud, item):
    folder, doc = _find(cloud, item)
    shared, settings = SHARED[item], doc["settings"]
    problems = []
    if (folder.parts[1], doc["tier"]) != (f"{shared['tier']}s", shared["tier"]):
        problems.append(f"must be a {shared['tier']}, in {cloud}/{shared['tier']}s/{item}")
    required = settings.get("required", [])
    for name, schema in shared["settings"].items():
        found = settings.get("properties", {}).get(name)
        if found is None:
            problems.append(f"setting {name} is missing; expected {_text(schema)}")
        elif _text(found) != _text(schema):
            problems.append(f"setting {name}: item.yaml has {_text(found)}, "
                            f"expected {_text(schema)}")
        if (name in required) != (name in shared["required"]):
            expected = "be" if name in shared["required"] else "not be"
            problems.append(f"setting {name}: must {expected} in settings.required")
    _report(cloud, item, problems)


@each_item
def test_only_listed_extra_settings(cloud, item):
    _, doc = _find(cloud, item)
    _report(cloud, item, [
        f"setting {name} is not shared by the clouds, so its description must start with "
        f"\"{cloud} only:\""
        for name, schema in doc["settings"].get("properties", {}).items()
        if name not in SHARED[item]["settings"]
        and not str(schema.get("description", "")).startswith(f"{cloud} only:")])


@each_item
def test_outputs_equal(cloud, item):
    _, doc = _find(cloud, item)
    expected, found = SHARED[item]["outputs"], doc["outputs"]
    _report(cloud, item,
            [f"output {name} is missing from item.yaml" for name in expected if name not in found]
            + [f"output {name} is not one of the outputs every cloud has: {', '.join(expected)}"
               for name in found if name not in expected])


def _variable_default(workdir, name):
    """The default of a variable in `workdir`/variables.tf, as Terraform itself reads it."""
    env = {**terraform_environment(online=False), "HOME": str(workdir),
           "TF_DATA_DIR": str(workdir / ".terraform"),
           # No provider is needed, and the usual cache may not be there yet.
           "TF_PLUGIN_CACHE_DIR": str(workdir)}
    done = subprocess.run([terraform_binary(), "console", "-no-color"], cwd=workdir, env=env,
                          input=f"jsonencode(var.{name})\n", capture_output=True, text=True)
    # An error does not always change the exit code.
    if done.returncode or "Error:" in done.stderr:
        raise ValueError(done.stderr.strip())
    printed = done.stdout.strip()
    # The value is unknown when the variable has no default.
    return _NO_DEFAULT if printed == "(known after apply)" else json.loads(json.loads(printed))


@each_item
def test_defaults_equal_the_table(cloud, item):
    folder, doc = _find(cloud, item)
    shared = SHARED[item]["settings"]
    # A shared setting has the table's default; one of this cloud alone, its own in item.yaml.
    expected = {name: schema.get("default", _NO_DEFAULT) for name, schema in shared.items()}
    expected.update({name: schema["default"]
                     for name, schema in doc["settings"].get("properties", {}).items()
                     if name not in shared and "default" in schema})
    problems = []
    with tempfile.TemporaryDirectory() as temporary:
        workdir = Path(temporary)
        # Alone, so that no init is needed: it declares no provider and calls no module.
        shutil.copy(CATALOG / folder / "variables.tf", workdir)
        for name, value in expected.items():
            wanted = "no default" if value is _NO_DEFAULT else f"default {_text(value)}"
            try:
                found = _variable_default(workdir, name)
            except ValueError as error:
                problems.append(f"setting {name}: expected {wanted}, but Terraform could not "
                                "read it from variables.tf, which must stand on its own:\n"
                                f"{error}")
                continue
            if found is _NO_DEFAULT:
                if value is not _NO_DEFAULT:
                    problems.append(f"setting {name}: variables.tf has no default, "
                                    f"expected {wanted}")
            elif value is _NO_DEFAULT or _text(found) != _text(value):
                problems.append(f"setting {name}: variables.tf has default {_text(found)}, "
                                f"expected {wanted}")
    _report(cloud, item, problems)

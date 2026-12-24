"""Settings and outputs that are the same on every cloud, as `shared_settings.yaml` lists them.

An item that is not in the catalog yet is skipped. Run with `-rs` to see which.
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path

import pytest
from cloud_factory.catalog import check_catalog
from cloud_factory.documents import dump_yaml, load_yaml
from cloud_factory.schemas import value_problems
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


@contextmanager
def _variables_alone(folder):
    """A folder that holds only the item's variables.tf, so that no init is needed: it declares no
    provider and calls no module."""
    with tempfile.TemporaryDirectory() as temporary:
        shutil.copy(CATALOG / folder / "variables.tf", temporary)
        yield Path(temporary)


def _console(workdir, expression, *args):
    env = {**terraform_environment(online=False), "HOME": str(workdir),
           "TF_DATA_DIR": str(workdir / ".terraform"),
           # No provider is needed, and the usual cache may not be there yet.
           "TF_PLUGIN_CACHE_DIR": str(workdir)}
    return subprocess.run([terraform_binary(), "console", "-no-color", *args], cwd=workdir,
                          env=env, input=f"{expression}\n", capture_output=True, text=True)


def _variable_default(workdir, name):
    """The default of a variable in `workdir`/variables.tf, as Terraform itself reads it."""
    done = _console(workdir, f"jsonencode(var.{name})")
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
    # A shared setting has the table's default; one of this cloud alone, its own in item.yaml. One
    # that is optional without a default is null, or Terraform would ask for it.
    required = SHARED[item]["required"]
    expected = {name: schema.get("default", _NO_DEFAULT if name in required else None)
                for name, schema in shared.items()}
    expected.update({name: schema["default"]
                     for name, schema in doc["settings"].get("properties", {}).items()
                     if name not in shared and "default" in schema})
    problems = []
    with _variables_alone(folder) as workdir:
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


# Strings that a `pattern` of a name, a path or an environment may or may not allow.
_PATTERN_STRINGS = ("", "A", "a", "-a", "a-", "a b", "a" * 21, "a" * 64, "relative", "a1", "a-b",
                    "a" * 20, "a" * 63, "/", "/a_b.c-d/E", "kube-system", "kubernetes")
_STRINGS = ("", "registry.example.com/team/app:1",
            "registry.example.com/team/app@sha256:" + "0" * 64)


def _candidates(schema):
    """Values to try on a setting, some that its schema allows and some that it does not."""
    found = [schema[key] for key in ("default",) if key in schema] + schema.get("enum", [])
    kind = schema.get("type")
    if kind in ("integer", "number"):
        low, high = schema.get("minimum"), schema.get("maximum")
        found += [value for value in (low, high) if value is not None]
        found += [] if low is None else [low - 1]
        found += [] if high is None else [high + 1]
        found += [schema[key] for key in ("exclusiveMinimum", "exclusiveMaximum") if key in schema]
        if kind == "integer":
            found.append((1 if low is None else low) + 0.5)
        if "enum" in schema:
            found.append(max(schema["enum"]) + 1)
    elif kind == "string":
        found += [*_STRINGS, *(_PATTERN_STRINGS if "pattern" in schema else ())]
        found += ["a" * schema[key] for key in ("minLength", "maxLength") if key in schema]
        found += ["a" * (schema["maxLength"] + 1)] if "maxLength" in schema else []
        found += ["not-a-listed-value"] if "enum" in schema else []
    elif kind == "boolean":
        found += [True, False]
    elif kind == "object" and "propertyNames" in schema:
        reserved = schema["propertyNames"].get("not", {}).get("enum", [])
        found += [{}, {"LOG_LEVEL": "info"}, {"A_1": "a b"}, {"lower": "x"}]
        found += [{name: "x"} for name in reserved]
    return found


def _constrained(schema):
    """Whether the schema refuses values that a Terraform type alone would let through."""
    keys = set(schema) - {"type", "title", "description", "default", "examples"}
    keys -= {key for key in ("items", "additionalProperties")
             if isinstance(schema.get(key), dict) and not _constrained(schema[key])}
    return bool(keys)


def _shown(value):
    text = _text(value)
    return text if len(text) <= 80 else f"{text[:40]}... ({len(text)} characters of JSON)"


def _validation_problem(workdir, name, schema, value):
    """What is wrong with how variables.tf treats one value, as `(key, message)`, or None. Values
    that meet the same Terraform error share a key."""
    # Terraform takes a string as it is written, and any other type as an expression.
    raw = isinstance(value, str) and schema.get("type") == "string"
    done = _console(workdir, "1", "-var", f"{name}={value if raw else json.dumps(value)}")
    refused, others = False, []
    for error in re.split(r"^(?=Error: |Warning: )", done.stderr, flags=re.MULTILINE):
        if error.startswith("Error: Invalid value for variable"):
            # Another variable's own default may fail its validation; that is found there.
            refused = refused or f'variable "{name}"' in error
        elif error.startswith("Error: "):
            others.append(error.strip())
    if done.returncode and not (refused or others):
        others.append(done.stderr.strip())
    valid = not value_problems(value, schema, [name])
    if valid and not (refused or others):
        return None
    if not valid and refused:
        return None
    expected = ("accepted, as item.yaml accepts it" if valid
                else "refused by a validation, as item.yaml refuses it")
    found = "\n".join(others) if others else "refused it" if refused else "accepted it"
    return ((name, found if others else _text(value)),
            f"setting {name} = {_shown(value)}: expected it to be {expected}; "
            f"variables.tf: {found}")


@each_item
def test_validations_match_item_yaml(cloud, item):
    folder, doc = _find(cloud, item)
    settings = doc["settings"].get("properties", {})
    # For a setting whose schema the values made here cannot break, or cannot satisfy.
    file = CATALOG / folder / "tests" / "candidates.yaml"
    extra = load_yaml(file) if file.is_file() else {}
    problems = [f"{folder.as_posix()}/tests/candidates.yaml: {name} is not a setting"
                for name in extra if name not in settings]
    cases = []
    for name, schema in settings.items():
        values = {_text(value): value for value in _candidates(schema) + extra.get(name, [])}
        if _constrained(schema) and not any(value_problems(value, schema, [name])
                                            for value in values.values()):
            problems.append(f"setting {name}: none of the values tried is one item.yaml refuses, "
                            "so its validation is not tested; list some, and some it accepts, "
                            f"under {name} in {folder.as_posix()}/tests/candidates.yaml")
        cases += [(name, schema, value) for value in values.values()]
    with _variables_alone(folder) as workdir, ThreadPoolExecutor(os.cpu_count()) as pool:
        found = pool.map(lambda case: _validation_problem(workdir, *case), cases)
        first = {}
        for key, message in filter(None, found):
            first.setdefault(key, message)
    problems += first.values()
    _report(cloud, item, problems)

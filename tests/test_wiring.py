"""What Terraform's own tests cannot see: what an item hands to its child modules. An item lists
what it relies on in its `tests/wiring.yaml`; the README has the format.

The values are those of the plan or state Terraform prints for a run of the item's own tests, so
this takes no run of its own: test_item's run serves both.
"""
import json
import re
from pathlib import Path

import harness
import pytest
import yaml
from cloud_factory.company import FACTORY_ITEMS
from cloud_factory.documents import parse_yaml
from cloud_factory.errors import SpecError
from jsonschema import Draft202012Validator

# The one module whose arguments nobody needs to check: its output is in every name.
_NOT_WIRED = "modules/names"


# ---- wiring.yaml ----

# Nothing may be empty: an empty entry would look like a check and be none.
_SCHEMA = {"type": "array", "minItems": 1, "items": {
    "type": "object", "additionalProperties": False, "required": ["run"], "properties": {
        "run": {"type": "string", "minLength": 1},
        "expect": {"type": "object", "minProperties": 1,
                   "additionalProperties": {"type": "object", "minProperties": 1}},
        "absent": {"type": "array", "minItems": 1, "items": {"type": "string", "minLength": 1}},
    }}}


def _file(folder: Path) -> str:
    return f"{folder.as_posix()}/tests/wiring.yaml"


def _misnamed(folder: Path, catalog: Path) -> list[str]:
    """Files that look meant as the item's wiring.yaml and would not be read."""
    here = catalog / folder
    found = (file.relative_to(here).as_posix() for pattern in ("wiring.*", "tests/wiring.*")
             for file in here.glob(pattern))
    return sorted(name for name in found if name != "tests/wiring.yaml")


def _required(folder: Path) -> bool:
    """Whether the item must check what it hands to the modules it calls."""
    return folder.parts[1] != "modules" and folder.name not in FACTORY_ITEMS


def wired_items(catalog: Path = harness.CATALOG) -> list[Path]:
    """The folders of the items with something to check."""
    return [folder for folder in harness.item_folders(catalog)
            if _required(folder) or (catalog / _file(folder)).is_file()
            or _misnamed(folder, catalog)]


def _load(folder: Path, catalog: Path) -> tuple[list[dict], list[str]]:
    """The entries of the item's wiring.yaml, none if there is no file, and what is wrong."""
    misnamed = [f"{folder.as_posix()}/{name}: is not read; the file is tests/wiring.yaml"
                for name in _misnamed(folder, catalog)]
    file = catalog / _file(folder)
    if misnamed or not file.is_file():
        return [], misnamed
    text = file.read_text(encoding="utf-8")
    try:
        yaml.compose(text, Loader=yaml.SafeLoader)  # reports a mistake at its own line
        # The factory's reader, which refuses a name given twice and leaves a date, such as a
        # policy's Version, as text. It wants `name: value` lines at the top, so give the list one.
        entries = parse_yaml("wiring:\n" + "".join(f"  {line}\n" for line in text.splitlines()))
    except yaml.MarkedYAMLError as error:
        return [], [f"{_file(folder)}: line {error.problem_mark.line + 1}: not valid YAML "
                    f"({error.problem})"]
    except SpecError as error:
        return [], [f"{_file(folder)}: {problem}" for problem in error.problems]
    entries = entries["wiring"]
    problems = []
    for error in Draft202012Validator(_SCHEMA).iter_errors(entries):
        where = "".join(f"[{part}]" if isinstance(part, int) else f".{part}"
                        for part in error.absolute_path)
        problems.append(f"{_file(folder)}: wiring{where}: {error.message}")
    if not problems:
        problems = [f"{_file(folder)}: wiring[{number}]: has neither expect nor absent"
                    for number, entry in enumerate(entries) if len(entry) == 1]
    return entries, problems


# ---- what a run showed ----

def _resources(module: dict):
    yield from module.get("resources", [])
    for child in module.get("child_modules", []):
        yield from _resources(child)


def _runs(messages: list[dict]) -> dict[str, list[tuple[str, dict]]]:
    """For each run's name, the test file and the resources of each run of that name. A resource is
    `(values, sensitive, unknown)` by its address; the last two mirror the values, with True where
    one is sensitive, or not known at plan time."""
    found = {}
    for message in messages:
        key = (message.get("@testfile"), message.get("@testrun"))
        if message["type"] == "test_run":
            found.setdefault(key, {})
        elif message["type"] == "test_state":
            state = message["test_state"].get("root_module", {})
            found[key] = {entry["address"]: (entry["values"], entry.get("sensitive_values", {}), {})
                          for entry in _resources(state) if "deposed_key" not in entry}
        elif message["type"] == "test_plan":
            found[key] = {
                entry["address"]: (change["after"], change.get("after_sensitive", {}),
                                   change.get("after_unknown", {}))
                for entry in message["test_plan"].get("resource_changes", [])
                if (change := entry["change"])["after"] is not None and "deposed" not in entry}
    runs = {}
    for (file, run), resources in found.items():
        runs.setdefault(run, []).append((file, resources))
    return runs


# ---- comparing ----

def _inside(marks, key):
    """The part of a `sensitive` or `unknown` tree that belongs to `key`."""
    if isinstance(marks, dict):
        return marks.get(key, False)
    if isinstance(marks, list):
        return marks[key] if key < len(marks) else False
    return marks  # True, or False, holds for all that is inside


def _redacted(value, sensitive):
    if sensitive is True:
        return "(sensitive)"
    if isinstance(value, dict):
        return {key: _redacted(child, _inside(sensitive, key)) for key, child in value.items()}
    if isinstance(value, list):
        return [_redacted(child, _inside(sensitive, i)) for i, child in enumerate(value)]
    return value


def _show(value) -> str:
    return "(sensitive)" if value == "(sensitive)" else json.dumps(value)


def _differences(path: str, wanted, found, sensitive, unknown):
    """What `found` does not match, as messages that start with the path inside the resource.

    Every name a map gives must match, and `found` may have more; an empty map matches only an
    empty one. A list must have as many entries, in the same order. `{json: ...}` matches a string
    of JSON.
    """
    hidden = harness._any_true(sensitive)

    def mismatch(more=""):
        want = "(sensitive)" if hidden else _show(wanted)
        return f"{path}: wanted {want}, found {_show(_redacted(found, sensitive))}{more}"

    if unknown is True or (not isinstance(wanted, (dict, list)) and harness._any_true(unknown)):
        yield f"{path}: is not known at plan time; use a run that applies"
    elif isinstance(wanted, dict) and list(wanted) == ["json"]:
        try:
            parsed = json.loads(found)
        except (TypeError, ValueError):
            yield f"{path}: is not JSON: {_show(_redacted(found, sensitive))}"
            return
        yield from _differences(path, wanted["json"], parsed, hidden, False)
    elif isinstance(wanted, dict) and isinstance(found, dict):
        if not wanted and (found or harness._any_true(unknown)):
            yield mismatch()
        for key, child in wanted.items():
            if _inside(unknown, key) is True:
                yield f"{path}.{key}: is not known at plan time; use a run that applies"
            elif key not in found:
                has = "(sensitive)" if sensitive is True else ", ".join(sorted(found)) or "nothing"
                yield f"{path} has no {key}; it has: {has}"
            else:
                yield from _differences(f"{path}.{key}", child, found[key],
                                        _inside(sensitive, key), _inside(unknown, key))
    elif isinstance(wanted, list) and isinstance(found, list):
        if len(wanted) != len(found):
            want = "(sensitive)" if hidden else _show(wanted)
            yield (f"{path}: wanted {len(wanted)} entries {want}, found {len(found)} entries "
                   f"{_show(_redacted(found, sensitive))}")
            return
        for i, (child, other) in enumerate(zip(wanted, found)):
            yield from _differences(f"{path}[{i}]", child, other, _inside(sensitive, i),
                                    _inside(unknown, i))
    # In Python true equals 1, which in Terraform it does not.
    elif wanted != found or isinstance(wanted, bool) != isinstance(found, bool):
        yield mismatch()


# A module's part of an address, such as `module.a.` or `module.b["x.y"].`.
_MODULES = re.compile(r'(?:module\.[\w-]+(?:\[(?:"(?:\\.|[^"\\])*"|\d+)\])?\.)*')


def _entry_problems(entry: dict, resources: dict):
    there = ", ".join(sorted(resources)) or "nothing"
    for address, attributes in entry.get("expect", {}).items():
        if address not in resources:
            yield f"there is no {address}; the run has: {there}"
            continue
        values, sensitive, unknown = resources[address]
        for name, wanted in attributes.items():
            if _inside(unknown, name) is True:
                yield f"{address}: {name}: is not known at plan time; use a run that applies"
            elif name not in values:
                yield f"{address} has no {name}; it has: {', '.join(sorted({*values, *unknown}))}"
            else:
                for difference in _differences(name, wanted, values[name],
                                               _inside(sensitive, name), _inside(unknown, name)):
                    yield f"{address}: {difference}"
    for address in entry.get("absent", []):
        found = [other for other in sorted(resources)
                 if other == address or other.startswith((f"{address}.", f"{address}["))]
        parent = _MODULES.match(address)[0]
        if found:
            yield f"{address} must be absent; the run has: {', '.join(found)}"
        # Without this a misspelled or overridden module would pass for an absent resource.
        elif not any(other.startswith(parent) for other in resources):
            yield (f"{address}: the run has nothing in {parent.rstrip('.')}, so this shows "
                   f"nothing; it has: {there}")


def _unchecked(folder: Path, done: harness.ItemRun, entries: list[dict], catalog: Path):
    """The modules the item calls and `expect` names nothing in."""
    named = [address for entry in entries for address in entry.get("expect", {})]
    root = catalog.resolve()
    for name, source in sorted(done.modules.items()):
        target = (root / folder / source).resolve()
        if not target.is_relative_to(root):
            continue  # not of the catalog
        parts = target.relative_to(root).parts
        # An item's folder is <cloud>/<tier>s/<name>.
        if len(parts) != 3 or parts[1] not in ("modules", "solutions", "blueprints") \
                or "/".join(parts[1:]) == _NOT_WIRED:
            continue
        if not any(address.startswith((f"module.{name}.", f"module.{name}[")) for address in named):
            yield (f"{_file(folder)}: expect names nothing in module.{name}, which is called "
                   f"from {'/'.join(parts)}")


def wiring_problems(folder: Path, done: harness.ItemRun,
                    catalog: Path = harness.CATALOG) -> list[str]:
    """What wiring.yaml says the item hands on and the run does not show, and what it must check
    and does not. `folder` is relative to `catalog`."""
    entries, problems = _load(folder, catalog)
    if problems:
        return problems
    runs = _runs(done.messages)
    for entry in entries:
        run = entry["run"]
        found = runs.get(run, [])
        if not found:
            problems.append(f"{_file(folder)}: there is no run {run}; the item's tests have: "
                            f"{', '.join(sorted(runs))}")
        elif len(found) > 1:
            files = ", ".join(sorted(file for file, _ in found))
            problems.append(f"{_file(folder)}: run {run}: is in more than one file, {files}; give "
                            "one of them another name")
        else:
            problems += [f"{_file(folder)}: run {run}: {problem}"
                         for problem in _entry_problems(entry, found[0][1])]
    if _required(folder):
        problems += _unchecked(folder, done, entries, catalog)
    return problems


# ---- the catalog's items ----

each_item = pytest.mark.parametrize(
    "folder", [pytest.param(folder, id=folder.as_posix()) for folder in wired_items()])


@each_item
def test_wiring(folder, item_runs):
    problems = wiring_problems(folder, item_runs[folder].result())
    assert not problems, "\n" + "\n".join(problems)

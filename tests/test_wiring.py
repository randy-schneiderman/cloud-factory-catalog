"""What Terraform's own tests cannot see: what an item hands to its child modules. An item lists
what it relies on in its `tests/wiring.yaml`; the README has the format.

The values are those of the plan or state Terraform prints for a run of the item's own tests, so
this takes no run of its own: test_item's run serves both.
"""
import json
import re
from functools import partial
from pathlib import Path

import harness
import pytest
import test_protection as protection
import yaml
from cloud_factory.company import FACTORY_ITEMS
from cloud_factory.documents import parse_yaml
from cloud_factory.errors import SpecError
from jsonschema import Draft202012Validator

# The one module whose arguments nobody needs to check: its output is in every name.
_NOT_WIRED = "modules/names"


# ---- wiring.yaml ----

_MARKER = re.compile(r"(---|\.\.\.)[ \t]*(#.*)?")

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
        entries = parse_yaml("wiring:\n" + "".join(
            "\n" if _MARKER.fullmatch(line) else f"  {line}\n" for line in text.splitlines()))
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


# ---- which addresses can be absent ----

_KEY = r'\[(?:"(?:\\.|[^"\\])*"|\d+)\]'
_CALL = re.compile(rf"module\.([\w-]+)({_KEY})?(?:\.|$)")
_RESOURCE = re.compile(rf"((?:data\.)?[\w-]+\.[\w-]+)({_KEY})?")


def _split(address: str) -> list[tuple[str, str | None]] | None:
    """The module calls of an address and then its resource, if it has one, each as `(name, key)`;
    None if it is no address. A module call's name is `module.<name>`."""
    parts, at = [], 0
    while call := _CALL.match(address, at):
        parts.append((f"module.{call[1]}", call[2]))
        at = call.end()
    if at < len(address):
        resource = _RESOURCE.fullmatch(address, at)
        if not resource or resource[1].startswith(("module.", "data.module.")):
            return None
        parts.append((resource[1], resource[2]))
    return parts or None


def _call_key(parts) -> str:
    """The module calls of an address as modules.json names them, such as `outer.inner`."""
    return ".".join(name.removeprefix("module.") for name, _ in parts if name.startswith("module."))


def _kind(key: str | None) -> str:
    return "without one" if key is None else \
        "with a string key" if key.startswith('["') else "with a number"


def _covers(parts, other) -> bool:
    """Whether the address split into `parts` takes in the one split into `other`: a call or
    resource without a key stands for all its instances, a module for all that is inside it."""
    return len(parts) <= len(other) and all(
        name == there and key in (None, its) for (name, key), (there, its) in zip(parts, other))


def _wrong_key(parts, resources: dict) -> str | None:
    """A key that the block it is on cannot have, as far as the run shows."""
    others = [split for split in map(_split, resources) if split]
    for i, (name, key) in enumerate(parts):
        names = [part for part, _ in parts[:i + 1]]
        kinds = {_kind(other[i][1]) for other in others
                 if [part for part, _ in other[:i + 1]] == names}
        if key is not None and kinds and _kind(key) not in kinds:
            calls = _call_key(parts[:i + 1])
            what = f"module.{calls.replace('.', '.module.')}" if name.startswith("module.") else \
                ".".join([*(part for part, _ in parts[:i]), name])
            return f"{what} has no such index; the run has it {' and '.join(sorted(kinds))}"
    return None


def _targets(block) -> list[str]:
    """The modules that `override_module` blocks in `block` replace, but not those in a `run`."""
    found = []
    for inner in block.blocks:
        if inner.kind == "override_module":
            texts = [token.text for token in inner.attributes.get("target", [])]
            found.append(".".join(texts[i + 2] for i in range(len(texts) - 2)
                                  if texts[i:i + 2] == ["module", "."]))
        elif inner.kind != "run":
            found += _targets(inner)
    return found


def _run_options(file: Path, run: str) -> tuple[list[str], str | None]:
    """The module calls, as `outer.inner`, that `override_module` replaces in one run, and why the
    run cannot show that something is absent, if its options say so."""
    if file.name.endswith(".json"):
        raise protection.UnreadableTerraform(f"{file.name}: is not read here; write the tests "
                                             "that use absent in a .tftest.hcl file")
    reader = protection._Reader(file.read_text(encoding="utf-8"), file.name)
    top = protection.Block("file", [], {}, [])
    reader.body(reader.tokens(), 0, top, nested=False)
    overridden, limit = _targets(top), None
    for block in top.blocks:
        if block.kind != "run" or block.labels != [run]:
            continue
        overridden += _targets(block)
        for options in (inner for inner in block.blocks if inner.kind == "plan_options"):
            if "target" in options.attributes:
                limit = "has plan_options target"
            elif [token.text for token in options.attributes.get("mode", [])] == ["refresh-only"]:
                limit = "is refresh-only"
    return overridden, limit


def _undeclared(address: str, parts, folder: Path, modules: dict, catalog: Path) -> str | None:
    """Why the resource of an address is not one that the Terraform of its module declares."""
    resource = parts[-1][0]
    if resource.startswith("module."):
        return None  # the address names a module call, which is checked by itself
    calls = _call_key(parts)
    root = catalog.resolve()
    target = (root / folder / modules.get(calls, ".")).resolve()
    if not target.is_relative_to(root):
        return (f"{address}: module.{calls.replace('.', '.module.')} is not of the catalog, so "
                "what it declares cannot be read")
    where = target.relative_to(root).as_posix()
    try:
        module = protection.read_module(target)
    except protection.UnreadableTerraform as error:
        return f"{address}: what {where} declares cannot be read: {error}"
    if resource not in {**module.resources, **module.data}:
        return f"{address}: {where} declares no {resource}"
    return None


def _absent_problem(address: str, resources: dict, modules: dict, overridden: list[str],
                    folder: Path, catalog: Path):
    """Why `address` is not shown to be absent, or None."""
    parts = _split(address)
    if parts is None:
        return f"{address} is not an address"
    calls = _call_key(parts)
    names = calls.split(".") if calls else []
    for length in range(1, len(names) + 1):
        key = ".".join(names[:length])
        if key not in modules:
            listed = ", ".join(f"module.{other.replace('.', '.module.')}"
                               for other in sorted(modules)) or "none"
            return (f"{address}: there is no module call module.{'.module.'.join(names[:length])}; "
                    f"the item has: {listed}")
        # An overridden module has no resources, whatever it would really create.
        if key in overridden:
            return (f"{address}: module.{key.replace('.', '.module.')} is overridden in this run, "
                    "so this shows nothing")
    if undeclared := _undeclared(address, parts, folder, modules, catalog):
        return undeclared
    there = ", ".join(sorted(resources)) or "nothing"
    if wrong := _wrong_key(parts, resources):
        return f"{address}: {wrong}"
    instances = {other: _split(other) or [] for other in sorted(resources)}
    if found := [other for other, split in instances.items() if _covers(parts, split)]:
        return f"{address} must be absent; the run has: {', '.join(found)}"
    # A module call that is named itself may have no instance. A resource inside a module with
    # nothing in it would pass however it is spelled.
    module = parts[:-1]
    if not parts[-1][0].startswith("module.") and module and \
            not any(_covers(module, split) for split in instances.values()):
        inside = address[:_MODULES.match(address).end()].rstrip(".")
        return (f"{address}: the run has nothing in {inside}, so this shows nothing; "
                f"it has: {there}")
    return None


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


def _entry_problems(entry: dict, resources: dict, absent):
    """`absent(address)` says why an address is not shown to be absent, or None."""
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
    for address in entry.get("absent", []) if absent else []:
        if problem := absent(address):
            yield problem


def _catalog_modules(folder: Path, modules: dict, catalog: Path):
    """`(call, folder)` for each module of the catalog that the item must check: those it calls,
    and those behind a module of its own that is no item."""
    root = catalog.resolve()
    stop = []
    for call, source in sorted(modules.items()):  # an outer call comes before those inside it
        if call.startswith(tuple(stop)):
            continue
        target = (root / folder / source).resolve()
        parts = target.relative_to(root).parts if target.is_relative_to(root) else ()
        # An item's folder is <cloud>/<tier>s/<name>. What it calls is its own business.
        if len(parts) == 3 and parts[1] in ("modules", "solutions", "blueprints"):
            stop.append(f"{call}.")
            if "/".join(parts[1:]) != _NOT_WIRED:
                yield call, "/".join(parts)


def _unchecked(folder: Path, done: harness.ItemRun, entries: list[dict], catalog: Path):
    """The modules the item must check and `expect` names nothing in."""
    named = [_call_key(_split(address) or []) for entry in entries
             for address in entry.get("expect", {})]
    for call, target in _catalog_modules(folder, done.modules, catalog):
        if not any(f"{name}.".startswith(f"{call}.") for name in named):
            yield (f"{_file(folder)}: expect names nothing in "
                   f"module.{call.replace('.', '.module.')}, which is called from {target}")


def wiring_problems(folder: Path, done: harness.ItemRun,
                    catalog: Path = harness.CATALOG) -> list[str]:
    """What wiring.yaml says the item hands on and the run does not show, and what it must check
    and does not. `folder` is relative to `catalog`."""
    entries, problems = _load(folder, catalog)
    if problems:
        return problems
    runs = done.runs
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
            file, resources = found[0]
            absent = None
            if "absent" in entry:
                try:
                    overridden, limit = _run_options(catalog / folder / file, run)
                except protection.UnreadableTerraform as error:
                    problems.append(f"{_file(folder)}: run {run}: absent: the overrides cannot "
                                    f"be read: {error}")
                else:
                    # A run that left something out would pass for one that shows it is not there.
                    if why := limit or (None if resources else "shows no resources"):
                        problems.append(f"{_file(folder)}: run {run}: absent: the run {why}, so "
                                        "it cannot show that anything is absent")
                    else:
                        absent = partial(_absent_problem, resources=resources,
                                         modules=done.modules, overridden=overridden,
                                         folder=folder, catalog=catalog)
            problems += [f"{_file(folder)}: run {run}: {problem}"
                         for problem in _entry_problems(entry, resources, absent)]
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

"""What Terraform's own tests cannot see: lifecycle settings, the order of resources, and the words
of a refusal. An item lists what it relies on in its `tests/protection.yaml`; the README has the
format.

The Terraform is read as text, by the small reader below, because no Terraform command reports
lifecycle settings. It needs no init and no network. Only `refusals` run Terraform.
"""
import json
import re
import shutil
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

import harness
import pytest
from cloud_factory.boundaries import expand_request
from cloud_factory.documents import load_yaml
from cloud_factory.errors import SpecError
from cloud_factory.render import render_account, render_foundation
from jsonschema import Draft202012Validator

# The factory's own items. They hold what a company cannot lose, and one added grant, trust or key
# there widens a team's rights: they must have a protection.yaml with these keys.
_MUST_PROTECT = ("foundation", "account", "boundary")
_MUST_HAVE = ("prevent_destroy", "resources")
# Those of them that the harness can render without running the chain.
_RENDERED = ("foundation", "account")


# ---- reading HCL ----

class UnreadableTerraform(ValueError):
    """Terraform that this reader does not understand. Nothing is guessed."""


@dataclass
class Token:
    kind: str  # id, str, num, punct or nl
    text: str
    line: int
    inside: list = field(default_factory=list)  # of a string: the tokens of each `${...}`, `%{...}`


@dataclass
class Block:
    kind: str
    labels: list[str]
    attributes: dict[str, list[Token]]
    blocks: list["Block"]


_TOKEN = re.compile(r"""
      (?P<space>[ \t\r]+ | (?:\#|//)[^\n]* | /\*.*?\*/)
    | (?P<nl>\n)
    | (?P<heredoc><<-?(?P<marker>[A-Za-z_][\w-]*)\r?\n)
    | (?P<quote>")
    | (?P<id>[A-Za-z_][\w-]*)
    | (?P<num>\d+(?:\.\d+)?(?:[eE][+-]?\d+)?)
    | (?P<punct>\.\.\.|==|!=|<=|>=|&&|\|\||=>|::|(?!/\*)[{}\[\]()=.,?:!+\-*/%<>~])
""", re.VERBOSE | re.DOTALL)
_OPENING, _CLOSING = "([{", ")]}"


class _Reader:
    def __init__(self, text: str, name: str):
        self.text, self.name, self.at = text, name, 0

    def fail(self, problem: str, line: int | None = None):
        line = line or self.text.count("\n", 0, self.at) + 1
        raise UnreadableTerraform(f"{self.name}:{line}: {problem}")

    def tokens(self, interpolation: bool = False) -> list[Token]:
        """All tokens, or those of one `${...}` up to the `}` that ends it."""
        found, depth = [], 0
        while self.at < len(self.text):
            line = self.text.count("\n", 0, self.at) + 1
            match = _TOKEN.match(self.text, self.at)
            if not match:
                self.fail(f"cannot read {self.text[self.at:self.at + 20]!r}")
            self.at = match.end()
            kind, text = match.lastgroup, match[0]
            if kind == "space":
                continue
            if kind == "quote":
                found.append(self.string(line))
            elif kind == "heredoc":
                found.append(self.string(line, match["marker"]))
                found.append(Token("nl", "\n", line))
            else:
                if text == "{":
                    depth += 1
                elif text == "}":
                    if interpolation and not depth:
                        return found
                    depth -= 1
                found.append(Token(kind, text, line))
        if interpolation:
            self.fail("a `${` or `%{` is never closed")
        return found

    def string(self, line: int, marker: str | None = None) -> Token:
        """A quoted string, or a heredoc that ends at a line holding only `marker`."""
        literal, inside = [], []
        end = marker and re.compile(rf"[ \t]*{re.escape(marker)}[ \t\r]*$", re.MULTILINE)
        while self.at < len(self.text):
            at_line = marker and self.text[self.at - 1] == "\n"
            if at_line and (done := end.match(self.text, self.at)):
                self.at = done.end() + 1
                return Token("str", "".join(literal), line, inside)
            two = self.text[self.at:self.at + 2]
            if self.text.startswith(("$${", "%%{"), self.at):
                literal.append(self.text[self.at + 1:self.at + 3])
                self.at += 3
            elif two in ("${", "%{"):
                self.at += 2
                inside.append(self.tokens(interpolation=True))
            elif not marker and two[0] == '"':
                self.at += 1
                return Token("str", "".join(literal), line, inside)
            elif not marker and two[0] == "\n":
                break
            else:
                size = 2 if two[0] == "\\" and not marker else 1
                literal.append(self.text[self.at:self.at + size])
                self.at += size
        self.fail("a string is never closed", line)

    def body(self, tokens: list[Token], at: int, block: Block, nested: bool) -> int:
        """Read attributes and blocks into `block`; return where its closing `}` ends."""
        while at < len(tokens):
            token = tokens[at]
            at += 1
            if token.kind == "nl":
                continue
            if token.text == "}" and nested:
                return at
            if token.kind != "id":
                self.fail(f"expected a name or a block, not {token.text!r}", token.line)
            if at < len(tokens) and tokens[at].text == "=":
                start, depth, at = at + 1, 0, at + 1
                while at < len(tokens):
                    text = tokens[at].text if tokens[at].kind in ("punct", "nl") else ""
                    if not depth and text in ("\n", "}"):
                        break
                    depth += 1 if text and text in _OPENING else 0
                    depth -= 1 if text and text in _CLOSING else 0
                    at += 1
                if depth or at == start or token.text in block.attributes:
                    self.fail(f"cannot read the value of {token.text}", token.line)
                block.attributes[token.text] = [t for t in tokens[start:at] if t.kind != "nl"]
                continue
            inner = Block(token.text, [], {}, [])
            while at < len(tokens) and tokens[at].kind in ("id", "str"):
                inner.labels.append(tokens[at].text)
                at += 1
            if at >= len(tokens) or tokens[at].text != "{":
                self.fail(f"cannot read what follows {token.text}", token.line)
            at = self.body(tokens, at + 1, inner, nested=True)
            block.blocks.append(inner)
        if nested:
            self.fail(f"the block {block.kind} is never closed")
        return at


# Each top-level block, with how many labels it has.
_BLOCKS = {"terraform": 0, "locals": 0, "variable": 1, "output": 1, "provider": 1, "module": 1,
           "check": 1, "resource": 2, "data": 2, "moved": 0, "import": 0, "removed": 0}


@dataclass
class Module:
    """The Terraform of one folder, by address: `type.name`, `data.type.name`, `module.name` and
    `local.name`."""
    resources: dict[str, Block] = field(default_factory=dict)
    data: dict[str, Block] = field(default_factory=dict)
    modules: dict[str, Block] = field(default_factory=dict)
    locals: dict[str, list[Token]] = field(default_factory=dict)
    variables: set[str] = field(default_factory=set)
    providers: set[str] = field(default_factory=set)  # those in required_providers

    def blocks(self) -> dict[str, Block]:
        return {**self.resources, **self.data, **self.modules}


def read_module(folder: Path) -> Module:
    module = Module()
    for file in sorted([*folder.glob("*.tf"), *folder.glob("*.tf.json")]):
        if file.name.startswith("."):
            continue  # Terraform skips hidden files
        if file.name.endswith(".json") or re.fullmatch(r"(.*_)?override\.tf", file.name):
            raise UnreadableTerraform(f"{file.name}: is not read here; write it in a plain "
                                      ".tf file")
        reader = _Reader(file.read_text(encoding="utf-8"), file.name)
        top = Block("file", [], {}, [])
        reader.body(reader.tokens(), 0, top, nested=False)
        if top.attributes:
            reader.fail(f"{next(iter(top.attributes))} is outside any block", 1)
        for block in top.blocks:
            if _BLOCKS.get(block.kind) != len(block.labels):
                reader.fail(f"cannot read the block {block.kind} {' '.join(block.labels)}", 1)
            name = ".".join(block.labels)
            if block.kind == "resource":
                module.resources[name] = block
            elif block.kind == "data":
                module.data[f"data.{name}"] = block
            elif block.kind == "module":
                module.modules[f"module.{name}"] = block
            elif block.kind == "locals":
                module.locals.update({f"local.{key}": value
                                      for key, value in block.attributes.items()})
            elif block.kind == "variable":
                module.variables.add(name)
            elif block.kind == "terraform":
                module.providers.update(*(inner.attributes for inner in block.blocks
                                          if inner.kind == "required_providers"))
    return module


# ---- what refers to what ----

def _expressions(block: Block, but=()):
    """Every value in a block and the blocks in it, as `(attribute, tokens)`."""
    for name, tokens in block.attributes.items():
        # `provider` names a configuration, and ignore_changes the block's own arguments.
        ignored = (block.kind, name) == ("lifecycle", "ignore_changes")
        if not ignored and name != "provider" and name not in but:
            yield name, tokens
    for inner in block.blocks:
        yield from _expressions(inner, but)


def _references(module: Module, tokens: list[Token]):
    """What the tokens refer to, as `(address, attribute)`. The attribute is None when the whole
    of it is used."""
    blocks = module.blocks()

    def text(at):
        return tokens[at].text if at < len(tokens) and tokens[at].kind != "str" else None

    for at, token in enumerate(tokens):
        for inner in token.inside:
            yield from _references(module, inner)
        if token.kind != "id" or (at and tokens[at - 1].text == ".") or text(at + 1) != ".":
            continue
        length = 3 if token.text == "data" else 2
        parts = [tokens[i].text for i in range(at, min(at + 2 * length - 1, len(tokens)), 2)]
        address = ".".join(parts)
        if address not in blocks and address not in module.locals:
            continue
        after = at + 2 * length - 1
        while True:  # past `[...]`, `.*` and `.0`
            if text(after) == "[":
                depth = 0
                while after < len(tokens):
                    depth += {"[": 1, "]": -1}.get(text(after), 0)
                    after += 1
                    if not depth:
                        break
            elif text(after) == "." and re.fullmatch(r"\*|\d+", text(after + 1) or ""):
                after += 2
            else:
                break
        yield address, text(after + 1) if text(after) == "." else None


def _depends_directly(module: Module, address: str, through_inputs: bool):
    """`(address, by depends_on)` for what `address` comes after. A module call passes on only its
    depends_on, as one of its outputs need not depend on what another of its inputs is. With
    `through_inputs` it passes on everything, for where too little would be the unsafe answer."""
    if address in module.locals:
        yield from ((other, False) for other, _ in _references(module, module.locals[address]))
        return
    for name, tokens in _expressions(module.blocks()[address]):
        if through_inputs or address not in module.modules or name == "depends_on":
            yield from ((other, name == "depends_on")
                        for other, _ in _references(module, tokens))


def _depends_on(module: Module, address: str, target: str,
                through_inputs: bool = False) -> bool:
    """Whether `address` comes after `target`, directly or not. A whole module only counts when
    some depends_on names it, or with `through_inputs`."""
    seen, todo = set(), [address]
    while todo:
        for other, explicit in _depends_directly(module, todo.pop(), through_inputs):
            if other == target and (explicit or through_inputs or target not in module.modules):
                return True
            if other not in seen:
                seen.add(other)
                todo.append(other)
    return False


def _reads(module: Module, address: str, target: str):
    """Each attribute of `target` that `address` reads, itself or through locals and what module
    calls are given, with the local or module call."""
    ordering = ("depends_on", "replace_triggered_by")
    todo = [(None, tokens) for _, tokens in _expressions(module.blocks()[address], but=ordering)]
    seen = set()
    while todo:
        through, tokens = todo.pop()
        for other, attribute in _references(module, tokens):
            if other == target:
                yield attribute, through
            elif other not in seen and other in module.locals:
                seen.add(other)
                todo.append((other, module.locals[other]))
            elif other not in seen and other in module.modules:
                # What it gives back may be anything it was given.
                seen.add(other)
                todo += [(other, value) for _, value in
                         _expressions(module.modules[other], but=ordering)]


def _lifecycle(block: Block, name: str) -> list[str]:
    """The tokens of a lifecycle setting, as text."""
    return [token.text for inner in block.blocks if inner.kind == "lifecycle"
            for token in inner.attributes.get(name, [])]


def _replacing(module: Module) -> list[str]:
    """The resources that set create_before_destroy."""
    return [address for address, block in module.resources.items()
            if _lifecycle(block, "create_before_destroy") not in ([], ["false"])]


def _replaced_inside(folder: Path, name: str, call: Block):
    """What in the module called as `name` from `folder`, or in one it calls, sets
    create_before_destroy, or keeps that from being seen."""
    value = call.attributes.get("source", [])
    source = value[0].text if len(value) == 1 and value[0].kind == "str" else ""
    if not source.startswith(("./", "../")) or not (folder / source).is_dir():
        yield (f'the source of {name}, "{source}", is not a local folder, so it cannot be seen '
               "whether it replaces first")
        return
    called = read_module(folder / source)
    for address in _replacing(called):
        yield f"create_before_destroy on {address} in {name}"
    for inner, block in called.modules.items():
        yield from _replaced_inside(folder / source, f"{name}.{inner}", block)


def _listed(tokens: list[str]) -> set[str]:
    """The entries of `[a, b["c"]]`, without spaces and quotes around keys."""
    entries, entry, depth = set(), "", 0
    for text in tokens[1:-1]:
        depth += {"[": 1, "]": -1}.get(text, 0)
        if text == "," and not depth:
            entries, entry = entries | {entry}, ""
        else:
            entry += text
    return entries | {entry} - {""}


def _named_in_depends_on(block: Block) -> set[str]:
    return _listed([token.text for token in block.attributes.get("depends_on", [])])


def _entry(name: str) -> str:
    """An entry of a lifecycle list, however it is spaced and quoted."""
    return "".join(name.split()).replace('"', "")


# ---- protection.yaml ----

# Nothing may be empty: an empty entry would look like a check and be none.
def _list_of(items):
    return {"type": "array", "items": items, "minItems": 1}


def _map_of(values):
    return {"type": "object", "additionalProperties": values, "minProperties": 1}


_WORD = {"type": "string", "minLength": 1}
_WORDS = _list_of(_WORD)
_SCHEMA = {"type": "object", "additionalProperties": False, "minProperties": 1, "properties": {
    "resources": _WORDS,
    "prevent_destroy": _WORDS,
    "create_before_destroy": _WORDS,
    "no_create_before_destroy": _WORDS,
    "ignore_changes": _map_of(_WORDS),
    "replace_triggered_by": _map_of(_WORDS),
    "depends_on": _map_of(_WORDS),
    "reads_only": _map_of(_map_of(_WORDS)),
    "refusals": _list_of({
        "type": "object", "additionalProperties": False, "required": ["set", "says"],
        "properties": {"set": {"type": "object", "minProperties": 1}, "says": _WORDS}}),
}}


def _file(folder: Path) -> str:
    return f"{folder.as_posix()}/tests/protection.yaml"


def _misnamed(folder: Path, catalog: Path) -> list[str]:
    """Files that look meant as the item's protection.yaml and would not be read."""
    here = catalog / folder
    found = (file.relative_to(here).as_posix() for pattern in ("protection.*", "tests/protection.*")
             for file in here.glob(pattern))
    return sorted(name for name in found if name != "tests/protection.yaml")


def protected_items(catalog: Path = harness.CATALOG) -> list[Path]:
    """The folders of the items with something to check."""
    return [folder for folder in harness.item_folders(catalog)
            if folder.name in _MUST_PROTECT or (catalog / _file(folder)).is_file()
            or _misnamed(folder, catalog)]


def _load(folder: Path, catalog: Path) -> tuple[dict, list[str]]:
    """The item's protection.yaml, and what is wrong with its shape."""
    misnamed = [f"{folder.as_posix()}/{name}: is not read; the file is tests/protection.yaml"
                for name in _misnamed(folder, catalog)]
    if misnamed:
        return {}, misnamed
    file = catalog / _file(folder)
    if not file.is_file():
        return {}, [f"{_file(folder)}: is missing; {folder.name} must list its resources and what "
                    "has prevent_destroy"]
    try:
        rules = load_yaml(file)
    except SpecError:  # not a set of `name: value` lines, or not YAML at all
        return {}, [f"{_file(folder)}: the file: must be a set of `name: value` lines"]
    problems = [f"{_file(folder)}: {'.'.join(map(str, error.absolute_path)) or 'the file'}: "
                f"{error.message}" for error in Draft202012Validator(_SCHEMA).iter_errors(rules)]
    if not problems and folder.name in _MUST_PROTECT:
        problems = [f"{_file(folder)}: {key}: {folder.name} must have it"
                    for key in _MUST_HAVE if key not in rules]
    return rules, problems


def static_problems(folder: Path, catalog: Path = harness.CATALOG) -> list[str]:
    """What protection.yaml asks of the item's Terraform and does not find there. `folder` is
    relative to `catalog`."""
    rules, problems = _load(folder, catalog)
    if problems:
        return problems
    module = read_module(catalog / folder)

    def problem(key, message):
        problems.append(f"{_file(folder)}: {key}: {message}")

    def known(key, address, among=None):
        if address in (module.resources if among is None else among):
            return True
        problem(key, f"the module has no {'resource' if among is None else 'block'} {address}")
        return False

    if "resources" in rules:
        # A module call can bring resources of its own, so it is listed too.
        made = {**module.resources, **module.modules}
        for address in sorted(set(made) - set(rules["resources"])):
            problem("resources", f"{address} is not listed")
        for address in sorted(set(rules["resources"]) - set(made)):
            problem("resources", f"the module has no resource or module call {address}")

    for key in ("prevent_destroy", "create_before_destroy"):
        for address in rules.get(key, []):
            if known(key, address) and _lifecycle(module.resources[address], key) != ["true"]:
                problem(key, f"{address} must have `{key} = true` in its lifecycle block")

    # Terraform extends create_before_destroy to everything the resource depends on.
    replacing = _replacing(module)
    for address in rules.get("no_create_before_destroy", []):
        if not known("no_create_before_destroy", address):
            continue
        for other in replacing:
            if other == address or _depends_on(module, other, address, through_inputs=True):
                problem("no_create_before_destroy", f"{address} is replaced before it is "
                        f"destroyed, because of create_before_destroy on {other}")
        for call, block in module.modules.items():
            if _depends_on(module, call, address, through_inputs=True):
                for found in _replaced_inside(catalog / folder, call, block):
                    problem("no_create_before_destroy", f"{address}, which {call} depends on: "
                            f"{found}")

    # What is ignored hides drift, so it must be declared exactly, also where nothing is.
    declared = rules.get("ignore_changes", {})
    for address in declared:
        known("ignore_changes", address)
    for address, block in module.resources.items():
        found = _lifecycle(block, "ignore_changes")
        found = {_entry(entry) for entry in (_listed(found) if found[:1] == ["["] else found)}
        wanted = {_entry(name) for name in declared.get(address, [])}
        if missing := sorted(wanted - found):
            problem("ignore_changes", f"{address} must ignore changes of {', '.join(missing)}")
        if extra := sorted(found - wanted):
            problem("ignore_changes", f"{address} ignores changes of {', '.join(extra)}, which is "
                    "not declared here")

    for address, others in rules.get("replace_triggered_by", {}).items():
        if not known("replace_triggered_by", address):
            continue
        found = {_entry(entry) for entry in
                 _listed(_lifecycle(module.resources[address], "replace_triggered_by"))}
        wanted = {_entry(name) for name in others}
        if missing := sorted(wanted - found):
            problem("replace_triggered_by", f"{address} must be replaced with "
                    f"{', '.join(missing)}")
        if extra := sorted(found - wanted):
            problem("replace_triggered_by", f"{address} is replaced with {', '.join(extra)}, "
                    "which is not declared here")

    blocks = module.blocks()
    for address, targets in rules.get("depends_on", {}).items():
        if known("depends_on", address, blocks):
            for target in targets:
                if target.startswith("var."):
                    if target[4:] not in module.variables:
                        problem("depends_on", f"the module has no variable {target}")
                    elif target not in _named_in_depends_on(blocks[address]):
                        problem("depends_on", f"{address} must have {target} in its own "
                                "depends_on")
                elif known("depends_on", target, blocks) and \
                        not _depends_on(module, address, target):
                    problem("depends_on", f"{address} does not depend on {target}")

    for address, others in rules.get("reads_only", {}).items():
        if not known("reads_only", address, blocks):
            continue
        for other, allowed in others.items():
            if not known("reads_only", other, blocks):
                continue
            for attribute, through in sorted(set(_reads(module, address, other)), key=str):
                if attribute not in allowed:
                    part = "the whole" if attribute is None else attribute
                    what = f"{part} of {other}"
                    problem("reads_only", f"{address} reads {what}"
                            + (f" through {through}" if through else "")
                            + f"; it may read only {', '.join(allowed)}")
    return problems


# ---- refusals ----

# An ID of a place in each cloud's form, for the account root.
_PLACE_IDS = {"azure": "/providers/Microsoft.Management/managementGroups/acme-{}",
              "aws": "ou-ab12-{:0>8}", "gcp": "folders/{}"}
_NOT_VARIABLES = ("source", "version", "providers", "depends_on", "count", "for_each")
_REFUSALS = ("Invalid value for variable", "Resource precondition failed",
             "Resource postcondition failed", "Module output value precondition failed")
_TESTS = "refusal-tests"


class _Stands:
    """Stands in for an approved item: only the module's source is made of it, which is not used."""
    source_url = path = item = version = ""


def _unescaped(value):
    """A value of a root the factory rendered, without the escapes that keep it from being read as
    a template."""
    if isinstance(value, str):
        return value.replace("$${", "${").replace("%%{", "%{")
    if isinstance(value, dict):
        return {_unescaped(key): _unescaped(child) for key, child in value.items()}
    if isinstance(value, list):
        return [_unescaped(child) for child in value]
    return value


def _base(folder: Path, catalog: Path, chain) -> dict:
    """The variables the factory would give the item: a refusal changes some of them. Empty for a
    module, and for another item of a cloud whose chain cannot run yet."""
    cloud, tier, name = folder.parts
    if tier == "modules":
        return {}
    if name in _RENDERED:
        company = harness.company_for(cloud, catalog=catalog)
        approved = {f"{cloud}/{name}": _Stands()}
        if name == "foundation":
            root = render_foundation(company, approved, {})
        else:
            boundary = expand_request(company, harness.request_for(company), today=harness.TODAY)[0]
            places = {place: _PLACE_IDS[cloud].format(number)
                      for number, place in enumerate(company["hierarchy"], 1)}
            root = render_account(company, boundary, places, approved, harness.TODAY)
    elif cloud not in dict(harness.available_chains(catalog)):
        return {}
    elif name == "boundary":
        root = chain(cloud)._root("boundary")
    else:
        use = harness.example_use(cloud, name, "example", catalog)
        name, root = "example", chain(cloud)._app_root([use])
    return {key: _unescaped(value) for key, value in root["module"][name].items()
            if key not in _NOT_VARIABLES}


def _test_file(module: Module, cloud: str, mocks: str | None, variables: dict) -> str:
    lines = []
    for provider in sorted(module.providers):
        source = mocks if provider == harness.PROVIDERS[cloud] else None
        lines += [f'mock_provider "{provider}" {{',
                  *([f'  source = "{source}"'] if source else []), "}"]
    lines.append("variables {")
    for name, value in variables.items():
        # As a string inside HCL, so that no value is read as a template.
        text = json.dumps(json.dumps(value)).replace("${", "$${").replace("%{", "%%{")
        lines.append(f"  {name} = jsondecode({text})")
    return "\n".join([*lines, "}", 'run "refusal" {', "  command = plan", "}", ""])


def _plan_refusals(folder: Path, workdir: Path, catalog: Path, module: Module,
                   cases: dict[str, dict]) -> dict[str, list[str]]:
    """Plan the item once with each case's variables, in a copy of its cloud. Returns the messages
    of each case's refusals, and under `other` + its name those of its other errors."""
    cloud = folder.parts[0]
    shutil.copytree(catalog / cloud, workdir / cloud,
                    ignore=shutil.ignore_patterns(".terraform*"))
    here = workdir / folder
    shutil.rmtree(here / _TESTS, ignore_errors=True)
    (here / _TESTS).mkdir()
    # Terraform wants it relative to the item's folder.
    mocks = "../../mocks" if (workdir / cloud / "mocks").is_dir() else None
    for name, variables in cases.items():
        (here / _TESTS / f"{name}.tftest.hcl").write_text(
            _test_file(module, cloud, mocks, variables), encoding="utf-8")
    with tempfile.TemporaryDirectory() as data:
        harness._init(here, Path(data))
        done = harness.run_terraform(here, Path(data), "test", f"-test-directory={_TESTS}", "-json")
    messages = [json.loads(line) for line in done.stdout.splitlines() if line.startswith("{")]
    errors = [m for m in messages if m.get("diagnostic", {}).get("severity") == "error"]
    if not any("test_summary" in m for m in messages):
        raise harness.TerraformError([m["diagnostic"]["summary"] + ": " + m["diagnostic"]["detail"]
                                      for m in errors] or [(done.stdout + done.stderr).strip()])
    found = {}
    for message in errors:
        case = Path(message.get("@testfile", "")).name.removesuffix(".tftest.hcl")
        diagnostic = message["diagnostic"]
        # Terraform adds where the rule is, which is no part of the message.
        detail = diagnostic.get("detail", "").split("\n\nThis was checked by")[0]
        if diagnostic["summary"] in _REFUSALS:
            found.setdefault(case, []).append(detail)
        else:
            found.setdefault(f"other {case}", []).append(f"{diagnostic['summary']}: {detail}")
    return found


def _says(messages: list[str], words: list[str]) -> bool:
    """Whether one message holds every word."""
    return any(all(word in message for word in words) for message in messages)


def refusal_problems(folder: Path, workdir: Path, catalog: Path = harness.CATALOG,
                     chain=None) -> list[str]:
    """What the item does not refuse as protection.yaml says. `workdir` must not hold the item yet.
    `chain(cloud)` gives the built chain, needed by items the factory does not run first."""
    rules, problems = _load(folder, catalog)
    refusals = rules.get("refusals", []) if not problems else []
    if not refusals:
        return problems
    module = read_module(catalog / folder)
    base = _base(folder, catalog, chain)
    cases = {}
    for number, refusal in enumerate(refusals):
        unknown = sorted(set(refusal["set"]) - module.variables)
        if unknown:
            problems.append(f"{_file(folder)}: refusals[{number}]: set: the module has no "
                            f"variable {', '.join(unknown)}")
        else:
            cases[f"refusal{number}"] = {**base, **refusal["set"]}
    # The base is planned too: what it is refused for by itself shows nothing about `set`.
    found = _plan_refusals(folder, workdir, catalog, module,
                           {"base": base, **cases}) if cases else {}
    for name in cases:
        number = int(name.removeprefix("refusal"))
        says = refusals[number]["says"]
        messages = found.get(name, [])
        if _says(found.get("base", []), says):
            problems.append(f"{_file(folder)}: refusals[{number}]: the base is already refused "
                            f"with {', '.join(says)}, so this shows nothing about set")
            continue
        if _says(messages, says):
            continue
        said = ("it was refused with:\n" + "\n".join(messages) if messages
                else "it was not refused" + "".join(
                    f"\n{error}" for error in found.get(f"other {name}", [])))
        problems.append(f"{_file(folder)}: refusals[{number}]: expected a refusal saying "
                        f"{', '.join(says)}; {said}")
    return problems


# ---- the catalog's items ----

each_item = pytest.mark.parametrize(
    "folder", [pytest.param(folder, id=folder.as_posix()) for folder in protected_items()])


@each_item
def test_protections(folder):
    problems = static_problems(folder)
    assert not problems, "\n" + "\n".join(problems)


@each_item
def test_refusals(folder, tmp_path, request):
    if not _load(folder, harness.CATALOG)[0].get("refusals"):
        return
    problems = refusal_problems(folder, tmp_path / "work",
                                chain=lambda cloud: request.getfixturevalue("chain")(cloud, "new"))
    assert not problems, "\n" + "\n".join(problems)

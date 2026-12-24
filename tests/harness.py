"""Run the catalog's items, and the roots the factory writes, in real Terraform.

Every provider of a cloud is simulated: no cloud account and no credentials are needed. Only
`terraform init` uses the network, to fetch the providers.
"""
import copy
import fcntl
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import threading
from contextlib import contextmanager
from dataclasses import dataclass
from datetime import date
from importlib import resources
from pathlib import Path

CATALOG = Path(__file__).resolve().parents[1]
FACTORY_SRC = Path(os.environ.get("CLOUD_FACTORY_SRC",
                                  CATALOG.parent / "cloud-factory" / "src")).resolve()
sys.path.insert(0, str(FACTORY_SRC))
try:
    import cloud_factory  # noqa: F401
except ModuleNotFoundError as error:
    raise ModuleNotFoundError(f"{error}. The tests need the factory package: set "
                              "CLOUD_FACTORY_SRC to the src folder of its repo") from error

from cloud_factory.apps import check_app  # noqa: E402
from cloud_factory.boundaries import Boundary, expand_request  # noqa: E402
from cloud_factory.catalog import CatalogItem, approved_items  # noqa: E402
from cloud_factory.company import (FACTORY_ITEMS, effective_company,  # noqa: E402
                                   load_defaults)
from cloud_factory.documents import load_yaml, parse_yaml  # noqa: E402
from cloud_factory.handoff import build_handoff  # noqa: E402
from cloud_factory.interview import company_from_answers  # noqa: E402
from cloud_factory.render import (render_account, render_app, render_boundary,  # noqa: E402
                                  render_foundation, to_tf_json)

PROVIDERS = {"azure": "azurerm", "aws": "aws", "gcp": "google"}
STARTING_POINTS = ("new", "existing")
_TIER_FOLDERS = ("modules", "solutions", "blueprints")

# ---- finding the catalog's items ----


def item_folders(catalog: Path = CATALOG) -> list[Path]:
    """Every item's folder, relative to `catalog`: `<cloud>/<tier>s/<name>`."""
    return sorted(folder.relative_to(catalog)
                  for cloud in PROVIDERS for tier in _TIER_FOLDERS
                  for folder in (catalog / cloud / tier).glob("*") if folder.is_dir())


def _item_folder(cloud: str, name: str, catalog: Path) -> Path | None:
    """The folder of an item that has an `item.yaml`, or None."""
    for tier in _TIER_FOLDERS:
        if (catalog / cloud / tier / name / "item.yaml").is_file():
            return catalog / cloud / tier / name
    return None


def item_doc(cloud: str, name: str, catalog: Path = CATALOG) -> dict:
    """An item's `item.yaml`."""
    return load_yaml(_item_folder(cloud, name, catalog) / "item.yaml")


def available_chains(catalog: Path = CATALOG) -> list[tuple[str, str]]:
    """(cloud, starting point) for each cloud that has a `boundary` item."""
    return [(cloud, start) for cloud in PROVIDERS if _item_folder(cloud, "boundary", catalog)
            for start in STARTING_POINTS]


def available_examples(catalog: Path = CATALOG) -> list[tuple[str, str]]:
    """(cloud, item) for each item a team can use, on the clouds whose chain can run."""
    clouds = {cloud for cloud, _ in available_chains(catalog)}
    return [(cloud, name) for cloud, tier, name in
            (folder.parts for folder in item_folders(catalog))
            if cloud in clouds and tier != "modules" and name not in FACTORY_ITEMS
            and _item_folder(cloud, name, catalog)]


def example_use(cloud: str, item: str, use_name: str, catalog: Path = CATALOG,
                **settings) -> dict:
    """An entry of an app spec: the settings in `tests/example.yaml`, and any given here."""
    folder = _item_folder(cloud, item, catalog)
    tier = folder.parent.name.removesuffix("s")
    use = {tier: f"{cloud}/{item}", "name": use_name,
           "settings": {**load_yaml(folder / "tests" / "example.yaml"), **settings}}
    if tier == "solution":
        use["no_blueprint_fits"] = "this is a test"
    return use


def tagged_copy(catalog: Path, dest: Path) -> Path:
    """A git repo at `dest` holding the catalog's clouds, with a tag `<cloud>/<name>/v<version>`
    for each item, as the factory expects of a release."""
    dest.mkdir(parents=True)
    for cloud in PROVIDERS:
        if (catalog / cloud).is_dir():
            shutil.copytree(catalog / cloud, dest / cloud,
                            ignore=shutil.ignore_patterns(".terraform*"))

    def git(*args):
        # Nothing may come from the machine's own git settings.
        env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        env.update(GIT_CONFIG_GLOBAL=os.devnull, GIT_CONFIG_NOSYSTEM="1",
                   GIT_AUTHOR_NAME="Test", GIT_AUTHOR_EMAIL="test@example.com",
                   GIT_COMMITTER_NAME="Test", GIT_COMMITTER_EMAIL="test@example.com")
        subprocess.run(["git", "-C", str(dest), *args], check=True, capture_output=True, env=env)

    git("init", "--quiet")
    git("add", "--all", "--force")
    git("commit", "--quiet", "--allow-empty", "-m", "Release")
    for folder in item_folders(dest):
        cloud, _, name = folder.parts
        version = load_yaml(dest / folder / "item.yaml")["version"]
        git("tag", f"{cloud}/{name}/v{version}")
    return dest


# ---- running Terraform ----

class TerraformError(Exception):
    """Terraform refused something. `problems` holds each error as Terraform worded it."""

    def __init__(self, problems: list[str]):
        self.problems = list(problems)
        super().__init__("\n".join(self.problems))


# Settings of the machine that must not reach Terraform: credentials, and anything that changes
# what a command does.
_NOT_PASSED_ON = ("AWS_", "ARM_", "AZURE_", "GOOGLE_", "GCLOUD_", "CLOUDSDK_", "TF_")
_PROXIES = ("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY")
_NOWHERE = "http://127.0.0.1:9"  # nothing listens here
# Callers may start as much as they like at once; this many Terraform processes really run.
_SLOTS = threading.BoundedSemaphore(os.cpu_count() or 1)


def terraform_binary() -> str:
    """The program named by the TERRAFORM variable, or `terraform` on the PATH."""
    found = os.environ.get("TERRAFORM") or shutil.which("terraform")
    if not found:
        raise TerraformError(["terraform was not found; put it on the PATH or set TERRAFORM to "
                              "its full path"])
    return found


def terraform_environment(online: bool) -> dict[str, str]:
    """The environment of a Terraform command: no credentials and, unless `online`, no network
    and no settings file, which may hold a login."""
    kept = ("TF_PLUGIN_CACHE_DIR", *(["TF_CLI_CONFIG_FILE"] if online else []))
    env = {key: value for key, value in os.environ.items()
           if key in kept or not key.startswith(_NOT_PASSED_ON)}
    env.setdefault("TF_PLUGIN_CACHE_DIR", str(CATALOG / ".terraform-cache"))
    env.update(TF_IN_AUTOMATION="1", CHECKPOINT_DISABLE="1",
               # Without this the cache is ignored where there is no lock file.
               TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE="true")
    if not online:
        for name in _PROXIES:
            env[name] = env[name.lower()] = _NOWHERE
        env["NO_PROXY"] = env["no_proxy"] = ""
    return env


def run_terraform(cwd: Path, data_dir: Path, *args: str, online: bool = False, stdout=None):
    """Run one command. Unless `online`, its home is an empty folder, so it finds no login that a
    cloud's own command line stored. What it prints goes to the file `stdout`, if given."""
    env = {**terraform_environment(online), "TF_DATA_DIR": str(data_dir)}
    with _SLOTS, tempfile.TemporaryDirectory() as empty:
        if not online:
            env["HOME"] = empty
        return subprocess.run([terraform_binary(), *args], cwd=cwd, env=env, text=True,
                              stdin=subprocess.DEVNULL, stdout=stdout or subprocess.PIPE,
                              stderr=subprocess.PIPE)


def _problem(diagnostic: dict) -> str:
    place = diagnostic.get("range")
    where = f"{place['filename']}:{place['start']['line']}: " if place else ""
    detail = diagnostic.get("detail")
    return f"{where}{diagnostic['summary']}" + (f": {detail}" if detail else "")


def _raise_if_failed(returncode: int, diagnostics, said: list[str], stderr: str) -> None:
    """Without an error to show, print what Terraform `said`, one line a message, and `stderr`.
    Never the rest of its output, which may hold a plan or state with secrets in it."""
    if returncode:
        problems = [_problem(entry) for entry in diagnostics if entry["severity"] == "error"]
        text = "\n".join([*said, stderr]).strip()
        raise TerraformError(problems or [text or f"terraform failed with exit code {returncode}"])


def _messages(done) -> list[dict]:
    """The JSON lines a command printed. Raises TerraformError if it failed."""
    messages = [json.loads(line) for line in done.stdout.splitlines() if line.startswith("{")]
    _raise_if_failed(done.returncode, [m["diagnostic"] for m in messages if "diagnostic" in m],
                     [m["@message"] for m in messages if "@message" in m], done.stderr)
    return messages


@contextmanager
def _cache_lock():
    """Hold the provider cache, which is not safe for two `terraform init` at once, whether they
    come from this test run or another one."""
    cache = Path(terraform_environment(online=True)["TF_PLUGIN_CACHE_DIR"])
    cache.mkdir(parents=True, exist_ok=True)
    with open(cache / ".init.lock", "w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


@contextmanager
def _own_lock_file(folder: Path):
    """Terraform keeps its lock file in the item's folder, and stops with an unknown provider if the
    file goes during a command. So whoever checks the item last removes it: each check holds the
    folder, and only one that is alone may delete. An old file would hold on to old versions."""
    def delete_if_alone() -> None:
        try:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return
        (folder / ".terraform.lock.hcl").unlink(missing_ok=True)

    held = os.open(folder, os.O_RDONLY)
    try:
        delete_if_alone()
        fcntl.flock(held, fcntl.LOCK_SH)
        try:
            yield
        finally:
            delete_if_alone()
    finally:
        os.close(held)


def _init(cwd: Path, data_dir: Path) -> None:
    with _cache_lock():
        _messages(run_terraform(cwd, data_dir, "init", "-backend=false", "-input=false", "-json",
                                online=True))


@dataclass(frozen=True)
class ItemRun:
    """What running an item's own tests showed, as far as test_wiring reads it."""
    # None unless asked for. By each run's name, the test file and the resources of each run of
    # that name. A resource is `(values, sensitive, unknown)` by its address; the last two mirror
    # the values, with True where one is sensitive, or not known at plan time.
    runs: dict[str, list[tuple[str, dict]]] | None
    modules: dict[str, str]  # the folder of every module call, by `name` or `outer.inner`


_MODULE_BLOCK = re.compile(r'^[ \t]*module[ \t]+"?[\w-]+"?[ \t]*\{', re.MULTILINE)


def _module_calls(data_dir: Path, folder: Path) -> dict[str, str]:
    """From the list `terraform init` writes: each call's folder, relative to the item's."""
    file = data_dir / "modules" / "modules.json"
    if not file.is_file():
        # Without the list, nothing would have to be checked.
        for source in folder.glob("*.tf"):
            text = re.sub(r"/\*.*?\*/", "", source.read_text(encoding="utf-8"), flags=re.DOTALL)
            if _MODULE_BLOCK.search(text):
                raise TerraformError([f"{file.name}: is missing, but {source.name} calls a "
                                      "module; this Terraform may keep the list elsewhere"])
        return {}
    # `test.tests.<file>.<run>` is a module that a run of a test uses instead of the item.
    return {module["Key"]: module["Dir"]
            for module in json.loads(file.read_text(encoding="utf-8"))["Modules"]
            if module["Key"] and not module["Key"].startswith("test.tests.")}


def _resources(module: dict):
    yield from module.get("resources", [])
    for child in module.get("child_modules", []):
        yield from _resources(child)


def _shown(message: dict) -> dict:
    """The resources of one plan or state, as ItemRun holds them."""
    kind = message["type"].removeprefix("test_")
    content = message[message["type"]]
    version = content.get(f"{kind}_format_version")
    # A key that another format renames would leave nothing to compare, or nothing to hide.
    if not str(version).startswith("1."):
        raise TerraformError([f"terraform test printed a {kind} of format {version}; only format "
                              "1 is read here"])
    try:
        if kind == "state":
            return {entry["address"]: (entry["values"], entry["sensitive_values"], {})
                    for entry in _resources(content.get("root_module", {}))
                    if "deposed_key" not in entry}
        return {entry["address"]: (change["after"], change["after_sensitive"],
                                   change["after_unknown"])
                for entry in content.get("resource_changes", [])
                if (change := entry["change"])["after"] is not None and "deposed" not in entry}
    except KeyError as error:
        raise TerraformError([f"terraform test printed a {kind} without {error.args[0]}, which "
                              "is read here"]) from error


def _read_test(lines):
    """Read what `terraform test -json` printed, one line at a time: with `-verbose` each plan and
    state comes with the whole schema of its providers, which would fill the memory. Returns how
    many runs passed, the diagnostics, the messages and the runs."""
    passed, diagnostics, said, found = 0, [], [], {}
    for line in lines:
        if not line.startswith("{"):
            continue
        message = json.loads(line)
        kind = message.get("type")
        key = (message.get("@testfile"), message.get("@testrun"))
        if "diagnostic" in message:
            diagnostics.append(message["diagnostic"])
        if "@message" in message:
            said.append(message["@message"])
        if "test_summary" in message:
            passed = message["test_summary"].get("passed", 0)
        if kind == "test_run":
            found.setdefault(key, {})
        elif kind in ("test_plan", "test_state"):
            found[key] = _shown(message)
    runs = {}
    for (file, run), resources in found.items():
        runs.setdefault(run, []).append((file, resources))
    return passed, diagnostics, said, runs


def run_item(folder: Path, wiring: bool = False) -> ItemRun:
    """Check one item the way its author does: format, `init`, `validate` and its own tests. With
    `wiring`, also keep what each run planned or applied, which costs time and memory."""
    with tempfile.TemporaryDirectory() as data:
        done = run_terraform(folder, Path(data), "fmt", "-check", "-recursive", "-no-color")
        if done.returncode:
            raise TerraformError([f"{file}: is not formatted; run terraform fmt"
                                  for file in done.stdout.splitlines()] or [done.stderr.strip()])
        with _own_lock_file(folder):
            _init(folder, Path(data))
            done = run_terraform(folder, Path(data), "validate", "-json")
            _raise_if_failed(done.returncode, json.loads(done.stdout)["diagnostics"], [],
                             done.stderr)
            modules = _module_calls(Path(data), folder)
            output = Path(data) / "test.jsonl"
            with open(output, "w", encoding="utf-8") as stdout:
                done = run_terraform(folder, Path(data), "test", "-json",
                                     *(["-verbose"] if wiring else []), stdout=stdout)
            with open(output, encoding="utf-8") as lines:
                passed, diagnostics, said, runs = _read_test(lines)
            _raise_if_failed(done.returncode, diagnostics, said, done.stderr)
    if not passed:
        raise TerraformError([f"{folder.name}: no test ran; add one to tests/*.tftest.hcl"])
    return ItemRun(runs if wiring else None, modules)


# ---- running a root ----

# `time` is simulated too, or an item that waits for a cloud would really wait. That works only
# for a provider the root names itself.
_TEST_FILE = """\
mock_provider "{provider}" {{
  source = "{mocks}"
}}

mock_provider "time" {{}}

run "plan" {{
  command = plan
}}

run "apply" {{}}
"""


def _apply(root: dict, cloud: str, workdir: Path, catalog: Path) -> tuple[dict, dict]:
    """Apply a root in simulation. Returns its outputs and its plan, as Terraform's JSON."""
    workdir = workdir.resolve()
    workdir.mkdir(parents=True, exist_ok=True)

    def local(path):
        # Relative, because Terraform copies a module with an absolute path elsewhere, and then
        # the modules beside it are missing.
        return Path(os.path.relpath(catalog.resolve() / path, workdir)).as_posix()

    root = copy.deepcopy(root)
    root["terraform"].pop("backend", None)
    root["terraform"]["required_providers"] = {"time": {"source": "hashicorp/time"}}
    for module in root["module"].values():
        # git::<address>//<folder>?ref=<tag>
        module["source"] = local(module["source"].rpartition("//")[2].partition("?")[0])
    (workdir / "main.tf.json").write_text(to_tf_json(root), encoding="utf-8")
    (workdir / "root.tftest.hcl").write_text(
        _TEST_FILE.format(provider=PROVIDERS[cloud], mocks=local(f"{cloud}/mocks")),
        encoding="utf-8")

    data_dir = workdir / ".terraform"
    _init(workdir, data_dir)
    messages = _messages(run_terraform(workdir, data_dir, "test", "-json", "-verbose"))
    plan = next(m["test_plan"] for m in messages if m["type"] == "test_plan")
    state = next(m["test_state"] for m in messages if m["type"] == "test_state")
    return {name: output["value"] for name, output in state.get("outputs", {}).items()}, plan


def run_root(root: dict, cloud: str, workdir: Path, catalog: Path = CATALOG) -> dict[str, object]:
    """Apply a root the factory rendered against the simulated provider; return its outputs.

    `workdir` must be empty. The modules are taken from the folders of `catalog`. As with a real
    apply, an output that is null is left out. Raises TerraformError.
    """
    return _apply(root, cloud, workdir, catalog)[0]


# ---- names that clash ----

# Settings that hold a resource's own name. A cloud adds its own under `also` in its names.yaml.
_NAME_SETTINGS = ("name", "bucket", "identifier", "service_name", "account_id", "secret_id",
                  "dataset_id", "repository_id", "role_id", "workload_identity_pool_id",
                  "final_snapshot_identifier", "family", "cluster_identifier", "function_name",
                  "custom_subdomain_name")
# Types that two uses may well repeat.
_MAY_REPEAT = re.compile(r"(time|random)_.*|google_project_service|google_.*_iam_member")
# Grants on gcp that take away access anyone else was given. aws_iam_policy is no grant.
_REPLACES_ACCESS = re.compile(r"(google_.*_iam)_(binding|policy)")
# Google gives these to everyone who can view the project. A binding without members takes that away.
_LEGACY_BUCKET_ROLES = ("roles/storage.legacyBucketReader", "roles/storage.legacyObjectReader")


def _name_rules(cloud: str, catalog: Path) -> tuple[set[str], tuple[str, ...]]:
    """From `<cloud>/names.yaml`: the types to skip, and the settings to compare."""
    file = catalog / cloud / "names.yaml"
    rules = load_yaml(file) if file.is_file() else {}
    unknown = set(rules) - {"nested", "also"}
    if unknown:
        raise ValueError(f"{cloud}/names.yaml: {', '.join(sorted(unknown))}: is not known; use "
                         "only nested and also")
    nested, also = rules.get("nested", {}), rules.get("also", [])
    if not (isinstance(nested, dict) and all(isinstance(why, str) for why in nested.values())):
        raise ValueError(f"{cloud}/names.yaml: nested: must be a map of resource type to what its "
                         "name is unique in, such as `a_database: the server`")
    if not (isinstance(also, list) and all(isinstance(setting, str) for setting in also)):
        raise ValueError(f"{cloud}/names.yaml: also: must be a list of setting names, such as "
                         "`[workspace_name]`")
    return set(nested), (*_NAME_SETTINGS, *also)


def _waits_for_an_argument(unknown, block: dict) -> bool:
    """Whether something the module gives this resource is known only once applied, such as the
    ID of the resource it belongs to. What the provider computes does not count."""
    if isinstance(unknown, list):
        return any(_waits_for_an_argument(entry, block) for entry in unknown)
    if not isinstance(unknown, dict):
        return bool(unknown)
    for name, value in unknown.items():
        inner = block.get("block_types", {}).get(name)
        if inner is not None:
            if _waits_for_an_argument(value, inner["block"]):
                return True
        elif not block["attributes"][name].get("computed") and _any_true(value):
            return True
    return False


def _any_true(value) -> bool:
    if isinstance(value, (dict, list)):
        return any(map(_any_true, value.values() if isinstance(value, dict) else value))
    return bool(value)


def _empties_a_legacy_role(resource: dict) -> bool:
    after = resource["change"]["after"]
    return (resource["type"] == "google_storage_bucket_iam_binding" and after.get("members") == []
            and after.get("role") in _LEGACY_BUCKET_ROLES)


def repeated_names(plan: dict, cloud: str, catalog: Path = CATALOG) -> list[str]:
    """What would clash in a plan that uses one item more than once, with the resources it is
    about: a name that resources of one type share, and resources that are the same in two uses.
    Grants that take away others' access are always reported.

    Only what is known at plan time can be compared.
    """
    nested, settings = _name_rules(cloud, catalog)
    names, same, problems = {}, {}, []
    for resource in plan.get("resource_changes", []):
        kind, address = resource["type"], resource["address"]
        if resource["mode"] != "managed":
            continue
        if _empties_a_legacy_role(resource):
            continue
        if grant := _REPLACES_ACCESS.fullmatch(kind):
            problems.append(f"{address}: takes away access that others were given; use "
                            f"{grant[1]}_member")
            continue
        if kind in nested or _MAY_REPEAT.fullmatch(kind):
            continue
        change = resource["change"]
        for setting in settings:
            value = change["after"].get(setting)  # absent if known only later
            if setting == "family" and kind.endswith("_parameter_group"):
                continue  # there it is the kind of database
            if isinstance(value, str):
                names.setdefault((kind, setting, value), []).append(address)
        schema = plan["provider_schemas"][resource["provider_name"]]["resource_schemas"][kind]
        if not _waits_for_an_argument(change["after_unknown"], schema["block"]):
            # `module.<use>.` differs between two uses; the rest of the address does not.
            inside = address.split(".", 2)[2]
            values = json.dumps(change["after"], sort_keys=True)
            same.setdefault((inside, values), []).append(address)
    problems += [f"{setting} {value}: {', '.join(addresses)}"
                 for (_, setting, value), addresses in names.items() if len(addresses) > 1]
    named = {address for addresses in names.values() if len(addresses) > 1
             for address in addresses}
    return problems + [f"the same settings: {', '.join(addresses)}" for addresses in same.values()
                       if len(addresses) > 1 and not named.issuperset(addresses)]


# ---- the company the chain runs for ----

# The day everything happens on.
TODAY = date(2026, 12, 22)
# The boundary's own subscription. On azure its network has to be in there.
AZURE_SUBSCRIPTION = "33333333-3333-3333-3333-333333333333"
_AZURE_NETWORK = (f"/subscriptions/{AZURE_SUBSCRIPTION}/resourceGroups/network/providers/"
                  "Microsoft.Network/virtualNetworks/shared-dev")
_AZURE_GROUPS = "/providers/Microsoft.Management/managementGroups"

# The interview answers that differ between clouds.
_ANSWERS = {
    "azure": {
        "root_id": f"{_AZURE_GROUPS}/00000000-0000-0000-0000-000000000000",
        "parent_id": f"{_AZURE_GROUPS}/acme",
        "billing_id": "/providers/Microsoft.Billing/billingAccounts/1234567/"
                      "enrollmentAccounts/7654321",
        "audit_log_destination": "/subscriptions/44444444-4444-4444-4444-444444444444/"
                                 "resourceGroups/audit/providers/Microsoft.Storage/"
                                 "storageAccounts/acmeauditlogs",
        "groups": {"platform-team": "11111111-1111-1111-1111-111111111111",
                   "team-orders": "22222222-2222-2222-2222-222222222222"},
        "state_bucket": "tfstate", "state_storage_account": "acmefactorytfstate",
        "state_resource_group": "acme-factory",
        "allowed_regions": ["eastus"],
        "networks": [{"name": "shared-dev", "env": "dev", "region": "eastus",
                      "id": _AZURE_NETWORK,
                      "subnets": [f"{_AZURE_NETWORK}/subnets/apps",
                                  f"{_AZURE_NETWORK}/subnets/containers"]}],
    },
    "aws": {
        "root_id": "r-ab12", "parent_id": "ou-ab12-11111111", "billing_id": "111122223333",
        "account_email": "aws+{boundary}@acme.example",
        "audit_log_destination": "arn:aws:s3:::acme-audit-logs",
        "groups": {"platform-team": "906790d2-0000-0000-0000-000000000001",
                   "team-orders": "906790d2-0000-0000-0000-000000000002"},
        "state_bucket": "acme-factory-tfstate", "state_region": "us-east-1",
        "allowed_regions": ["us-east-1"],
        "networks": [{"name": "shared-dev", "env": "dev", "region": "us-east-1",
                      "id": "vpc-0a1b2c3d4e5f60718",
                      "subnets": ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"]}],
    },
    "gcp": {
        "root_id": "organizations/123456789012", "parent_id": "folders/210987654321",
        "billing_id": "000000-000000-000000",
        "audit_log_destination": "storage.googleapis.com/acme-audit-logs",
        "groups": {"platform-team": "platform@acme.example", "team-orders": "orders@acme.example"},
        "state_bucket": "acme-factory-tfstate",
        "allowed_regions": ["us-east1"],
        "networks": [{"name": "shared-dev", "env": "dev", "region": "us-east1",
                      "id": "projects/acme-network/global/networks/shared-dev",
                      "subnets": ["projects/acme-network/regions/us-east1/subnetworks/apps",
                                  "projects/acme-network/regions/us-east1/subnetworks/data"]}],
    },
}


def company_for(cloud: str, starting_point: str = "new", catalog: Path = CATALOG) -> dict:
    """The effective settings of a test company on `cloud`.

    It approves every solution and blueprint of `catalog` at its present version, and nothing
    else. Its team may combine solutions.
    """
    approved = {item: False for item in load_defaults(cloud)["catalog"]["approved"]
                if item.partition("/")[2] not in FACTORY_ITEMS}
    for folder in item_folders(catalog):
        if folder.parts[0] == cloud and folder.parts[1] != "modules":
            version = load_yaml(catalog / folder / "item.yaml")["version"]
            approved[f"{cloud}/{folder.name}"] = {"source": "public", "version": version}
    answers = {
        "cloud": cloud, "starting_point": starting_point, "company": "acme",
        "factory_repo": "acme/cloud-factory", "state_prefix": "factory/",
        "platform_group": "platform-team",
        "trusted": [{"group": "team-orders", "boundaries": ["*"]}],
        "tags": {"managed_by": "cloud-factory"},
        "catalog_sources": [{"name": "public",
                             "url": "https://github.com/acme/cloud-factory-catalog.git"}],
        "approved": approved,
        "discuss": "#platform-help", "work_items_system": "jira", "work_items_project": "PLAT",
        "work_items_template": "https://example.com/work-item.md",
        **_ANSWERS[cloud],
    }
    if starting_point == "new":
        del answers["parent_id"]
    questions = resources.files("cloud_factory").joinpath("data", "questions.yaml")
    questions = parse_yaml(questions.read_text(encoding="utf-8"))["questions"]
    return effective_company(company_from_answers(questions, answers))


def request_for(company: dict, existing_id: str | None = None) -> dict:
    """A request for the boundary `acme-orders-dev`, on the company's one network.

    `existing_id` is a subscription someone else made, on azure only.
    """
    network = company["networks"][0]
    environment = {"place": "workloads/nonprod", "network": network["name"]}
    if existing_id is not None:
        environment["existing_id"] = existing_id
    return {"schema": "request/v1", "app": "orders", "owner_group": "team-orders",
            "team_repo": "acme/orders",
            "team_repo_ids": {"owner": "1234567", "repository": "7654321"},
            "cost_center": "1234", "region": network["region"],
            "environments": {network["env"]: environment}}


# ---- the chain: foundation, account, boundary, handoff, app ----

@dataclass(frozen=True)
class AppRun:
    outputs: dict[str, dict]  # the outputs of each use, by the use's name
    repeated_names: list[str]


@dataclass
class Chain:
    """One boundary, built step by step. Each step is rendered from the outputs of the ones
    before it, by the factory's own code, and applied in simulation."""
    company: dict
    boundary_spec: Boundary
    approved: dict[str, CatalogItem]
    catalog: Path
    workdir: Path
    foundation: dict | None = None  # outputs of the root
    account: dict | None = None  # outputs of the root
    boundary: dict | None = None  # outputs of the root
    handoff: dict | None = None  # the document

    def _root(self, step: str) -> dict:
        if step == "foundation":
            return render_foundation(self.company, self.approved, {})
        if step == "account":
            return render_account(self.company, self.boundary_spec,
                                  self.foundation["place_ids"], self.approved, TODAY)
        return render_boundary(self.company, self.boundary_spec, self.account, self.approved,
                               TODAY)

    def _app_root(self, uses: list[dict]) -> dict:
        app = {"schema": "app/v1", "boundary": "./handoff.dev.yaml", "use": uses}
        checked = check_app(app, copy.deepcopy(self.handoff), self.handoff, self.approved,
                            self.company, TODAY)
        return render_app(self.handoff, checked)

    def build(self) -> "Chain":
        """Run every step up to the handoff."""
        for step in ("foundation", "account", "boundary"):
            outputs = run_root(self._root(step), self.company["cloud"], self.workdir / step,
                               self.catalog)
            setattr(self, step, outputs)
        self.handoff = build_handoff(self.company, self.boundary_spec, self.account,
                                     self.boundary, self.approved, TODAY)
        return self

    def render(self, uses: list[dict]) -> dict[str, str]:
        """The text of every root, rendered again. The app root is there if `uses` is not empty."""
        roots = {step: self._root(step) for step in ("foundation", "account", "boundary")}
        if uses:
            roots["app"] = self._app_root(uses)
        return {name: to_tf_json(root) for name, root in roots.items()}

    def run_app(self, uses: list[dict]) -> AppRun:
        """Check, render and apply an app. `uses` is the `use` list of an app spec."""
        root = self._app_root(uses)
        # The factory's app root has no outputs, so read them through outputs added here. Inside
        # a map, one that is null can still be seen.
        root["output"] = {
            name: {"value": {output: f"${{module.{name}.{output}}}" for output in outputs}}
            for name, outputs in self._outputs_of(uses).items()}
        workdir = Path(tempfile.mkdtemp(prefix="app-", dir=self.workdir))
        outputs, plan = _apply(root, self.company["cloud"], workdir, self.catalog)
        return AppRun(outputs, repeated_names(plan, self.company["cloud"], self.catalog))

    def _outputs_of(self, uses):
        found = {}
        for use in uses:
            item = use.get("blueprint") or use["solution"]
            name = use.get("name") or item.partition("/")[2].replace("-", "_")
            found[name] = self.approved[item].outputs
        return found

    def app(self, uses: list[dict]) -> dict[str, dict]:
        """`run_app`, returning only the outputs of each use, by the use's name."""
        return self.run_app(uses).outputs


def build_chain(cloud: str, starting_point: str, workdir: Path, catalog: Path = CATALOG,
                existing_id: str | None = None) -> Chain:
    """A boundary of the test company, from the foundation to the handoff."""
    company = company_for(cloud, starting_point, catalog)
    clone = tagged_copy(catalog, workdir / "catalog")
    request = request_for(company, existing_id)
    return Chain(company=company, boundary_spec=expand_request(company, request, today=TODAY)[0],
                 approved=approved_items(company, {"public": clone}), catalog=clone,
                 workdir=workdir).build()

"""Fixtures for the catalog's tests.

The slow parts do not depend on each other, so the first test that needs one starts all that the
selected tests will need. The harness limits how many Terraform processes run at once.
"""
import threading
from concurrent.futures import ThreadPoolExecutor

import harness
import pytest


def _selected(request, test_name):
    """The parameters of each selected case of a test."""
    return [item.callspec.params for item in request.session.items
            if getattr(item, "originalname", None) == test_name and hasattr(item, "callspec")]


@pytest.fixture(scope="session")
def _pool():
    # Enough threads that one waiting for another never holds up the rest.
    pool = ThreadPoolExecutor(max_workers=256)
    yield pool
    pool.shutdown(cancel_futures=True)


@pytest.fixture(scope="session")
def company_for():
    """`company_for(cloud, starting_point)`: the effective settings of the test company."""
    return harness.company_for


@pytest.fixture(scope="session")
def chain(request, _pool, tmp_path_factory):
    """`chain(cloud, starting_point, existing_id=None) -> Chain`, built once for each."""
    started, lock = {}, threading.Lock()

    def start(cloud, starting_point, existing_id=None):
        key = (cloud, starting_point, existing_id)
        with lock:
            if key not in started:
                workdir = tmp_path_factory.mktemp(f"{cloud}-{starting_point}")
                started[key] = _pool.submit(harness.build_chain, cloud, starting_point, workdir,
                                            existing_id=existing_id)
            return started[key]

    for params in _selected(request, "test_chain"):
        start(params["cloud"], params["start"])
    return lambda *args, **kwargs: start(*args, **kwargs).result()


@pytest.fixture(scope="session")
def example_runs(request, _pool, chain):
    """The outputs of each selected example, as `{(cloud, item): Future}`. The use is `example`."""
    def run(cloud, item):
        return chain(cloud, "new").app([harness.example_use(cloud, item, "example")])

    return {(params["cloud"], params["item"]): _pool.submit(run, params["cloud"], params["item"])
            for params in _selected(request, "test_example_runs_from_the_handoff")}


@pytest.fixture(scope="session")
def twice_runs(request, _pool, chain):
    """Each selected item used twice in one app, as `{(cloud, item): Future}`. The uses, and the
    items' own setting `name`, are `one` and `two`."""
    def run(cloud, item):
        return chain(cloud, "new").run_app(
            [harness.example_use(cloud, item, name, name=name) for name in ("one", "two")])

    return {(params["cloud"], params["item"]): _pool.submit(run, params["cloud"], params["item"])
            for params in _selected(request, "test_same_item_twice")}


@pytest.fixture(scope="session")
def item_runs(request, _pool):
    """The run of each selected item, as `{folder: Future}`. test_wiring reads the same run."""
    wired = {params["folder"] for params in _selected(request, "test_wiring")}
    folders = dict.fromkeys([*(params["folder"] for params in _selected(request, "test_item")),
                             *wired])
    return {folder: _pool.submit(harness.run_item, harness.CATALOG / folder, folder in wired)
            for folder in folders}

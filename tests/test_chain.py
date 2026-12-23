"""The roots the factory writes, run one after the other, each with the outputs of the last.

A cloud joins by itself: its chain once it has a `boundary` item, each example once its folder
exists.
"""
import pytest
from harness import (AZURE_SUBSCRIPTION, available_chains, available_examples, example_use,
                     item_doc)

CLOUDS = list(dict.fromkeys(cloud for cloud, _ in available_chains()))


@pytest.mark.parametrize("cloud,start", available_chains())
def test_chain(cloud, start, chain):
    c = chain(cloud, start)
    assert set(c.foundation["place_ids"]) == set(c.company["hierarchy"])
    assert set(c.account["enforced_by"]) == set(c.company["guardrails"])
    # The items' own tests plan only, so they cannot see these claims, which wait for the apply.
    assert set(c.account["enforced_by"].values()) <= {"cloud", "pipeline"}
    if c.company["guardrails"]["public_ip"] == "denied":
        assert c.account["enforced_by"]["public_ip"] == "cloud"
    # Only aws has a role to sign in with. Terraform keeps no output that is null.
    assert ("admin_role" in c.account) == (cloud == "aws")
    assert cloud != "aws" or f"::{c.account['cloud_id']}:" in c.account["admin_role"]
    assert c.handoff["schema"] == "handoff/v1"


@pytest.mark.parametrize("cloud", [cloud for cloud in CLOUDS if cloud == "azure"])
def test_chain_with_a_supplied_subscription(cloud, chain):
    c = chain(cloud, "existing", existing_id=AZURE_SUBSCRIPTION)
    assert c.account["cloud_id"] == AZURE_SUBSCRIPTION
    assert c.handoff["boundary"]["cloud_id"] == AZURE_SUBSCRIPTION


@pytest.mark.parametrize("cloud,item", available_examples())
def test_example_runs_from_the_handoff(cloud, item, example_runs):
    doc = item_doc(cloud, item)
    # An example that sets more would hide a default that does not work.
    given = example_use(cloud, item, "example")["settings"]
    assert set(given) == set(doc["settings"].get("required", []))
    outputs = example_runs[cloud, item].result()["example"]
    assert set(outputs) == set(doc["outputs"])
    assert [name for name, value in outputs.items() if value is None] == []


@pytest.mark.parametrize("cloud,item", available_examples())
def test_same_item_twice(cloud, item, twice_runs):
    run = twice_runs[cloud, item].result()
    assert set(run.outputs) == {"one", "two"}
    assert not run.repeated_names, "\n".join([
        "two uses of this item clash:", *run.repeated_names,
        "Give each resource a name with the setting `name` in it. If it has no name, put the name "
        "in its description. If a name only has to be unique inside another resource, list its "
        f"type in {cloud}/names.yaml."])


@pytest.mark.parametrize("cloud", CLOUDS)
def test_roots_are_deterministic(cloud, chain):
    c = chain(cloud, "new")
    uses = [example_use(cloud, item, item.replace("-", "_"))
            for other, item in available_examples() if other == cloud]
    assert c.render(uses) == c.render(uses)

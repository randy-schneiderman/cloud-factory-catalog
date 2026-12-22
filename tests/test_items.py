"""Every item of the catalog: its own Terraform tests, and the factory's check of its item.yaml."""
import pytest
from cloud_factory.catalog import check_catalog
from harness import CATALOG, item_folders


@pytest.mark.parametrize("folder", item_folders(), ids=str)
def test_item(folder, item_runs):
    item_runs[folder].result()


@pytest.mark.skipif(not item_folders(), reason="the catalog has no items yet")
def test_catalog_check():
    check_catalog(CATALOG)

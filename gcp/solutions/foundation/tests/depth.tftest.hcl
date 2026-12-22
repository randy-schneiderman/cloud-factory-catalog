# A file of its own: a later run that drops an earlier run's places is stopped by prevent_destroy.

mock_provider "google" {
  source = "../../mocks"
}

variables {
  company        = "acme"
  starting_point = "new"
  org            = { root_id = "organizations/123456789012", billing_id = "000000-000000-000000" }
  hierarchy      = ["platform", "workloads", "workloads/prod"]
  policies       = []
  tags           = { managed_by = "cloud-factory" }
}

run "five_levels" {
  variables {
    hierarchy = ["a/b/c/d/e", "workloads/abcdefghijklmnopqrstuvwxyz1234"]
  }

  override_resource {
    target = google_folder.level1["a"]
    values = { name = "folders/1" }
  }

  override_resource {
    target = google_folder.level2["a/b"]
    values = { name = "folders/2" }
  }

  override_resource {
    target = google_folder.level3["a/b/c"]
    values = { name = "folders/3" }
  }

  override_resource {
    target = google_folder.level4["a/b/c/d"]
    values = { name = "folders/4" }
  }

  override_resource {
    target = google_folder.level5["a/b/c/d/e"]
    values = { name = "folders/5" }
  }

  assert {
    condition     = google_folder.level2["a/b"].parent == "folders/1" && google_folder.level3["a/b/c"].parent == "folders/2" && google_folder.level4["a/b/c/d"].parent == "folders/3" && google_folder.level5["a/b/c/d/e"].parent == "folders/4"
    error_message = "each level sits under the one above"
  }

  assert {
    condition     = google_folder.level3["a/b/c"].deletion_protection && google_folder.level4["a/b/c/d"].deletion_protection && google_folder.level5["a/b/c/d/e"].deletion_protection
    error_message = "folders must be protected from deletion"
  }

  assert {
    condition     = output.place_ids["a/b/c/d/e"] == "folders/5"
    error_message = "a place five deep has an ID"
  }
}

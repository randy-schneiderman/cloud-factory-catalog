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

# The mocks give every folder the same ID.
override_resource {
  target = google_folder.level1["workloads"]
  values = { name = "folders/100000000002" }
}

override_resource {
  target = google_folder.level2["workloads/prod"]
  values = { name = "folders/200000000001" }
}

# The contract: a/b sits under a, listed or not.
run "unlisted_parent" {
  variables {
    hierarchy = ["workloads/prod"]
  }

  assert {
    condition     = google_folder.level1["workloads"].parent == "organizations/123456789012" && google_folder.level2["workloads/prod"].parent == "folders/100000000002"
    error_message = "the unlisted parent must be made, and prod placed under it"
  }

  assert {
    condition     = output.place_ids == tomap({ "workloads/prod" = "folders/200000000001" })
    error_message = "place_ids holds only the paths in hierarchy"
  }
}


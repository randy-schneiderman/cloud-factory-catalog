mock_provider "google" {
  source = "../../mocks"
}

mock_provider "time" {}

run "account" {
  variables {
    name = "reader"
  }

  assert {
    condition     = google_service_account.this.account_id == "reader"
    error_message = "the service account must have the given ID"
  }

  assert {
    condition     = output.email == "sample@acme-orders-dev.iam.gserviceaccount.com"
    error_message = "the email must come from the shared mocks"
  }
}

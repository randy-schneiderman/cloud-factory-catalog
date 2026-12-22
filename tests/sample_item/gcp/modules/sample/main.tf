# The tests of the harness run this item. It is not part of the catalog.

resource "google_service_account" "this" {
  account_id = var.name

  lifecycle {
    prevent_destroy = true
  }
}

resource "time_sleep" "account_is_visible" {
  create_duration = "10m"
  depends_on      = [google_service_account.this]
}

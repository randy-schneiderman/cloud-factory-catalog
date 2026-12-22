# With central, the project's audit logs also go to the company's bucket. The project keeps its own.

locals {
  audit_bucket = var.guardrails.audit_logs == "central" ? trimprefix(var.log_destination, "storage.googleapis.com/") : null
}

resource "google_logging_project_sink" "audit" {
  count = var.guardrails.audit_logs == "central" ? 1 : 0

  project                = google_project.this.project_id
  name                   = "factory-audit"
  description            = "Sends this project's audit logs to the company."
  destination            = "storage.googleapis.com/${local.audit_bucket}"
  filter                 = "logName:\"cloudaudit.googleapis.com\""
  unique_writer_identity = true
}

# Create only: the writer can neither read nor replace what is there.
resource "google_storage_bucket_iam_member" "audit_writer" {
  count = var.guardrails.audit_logs == "central" ? 1 : 0

  bucket = local.audit_bucket
  role   = "roles/storage.objectCreator"
  member = google_logging_project_sink.audit[0].writer_identity

  # With another bucket, the grant on the new one comes before the old one goes.
  lifecycle {
    create_before_destroy = true
  }
}

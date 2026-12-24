locals {
  project = var.context.boundary.cloud_id

  # The validations of context and subnet make sure that there is one.
  subnet_id = [for subnet in var.context.network.subnets : subnet
    if split("/", subnet)[3] == var.context.boundary.region
  && (var.subnet == null || split("/", subnet)[5] == var.subnet)][0]

  environment = merge(var.variables, {
    DATABASE_HOST     = module.postgres.host
    DATABASE_NAME     = module.postgres.database
    DATABASE_USER     = module.postgres.user
    DATABASE_AUTH     = "iam"
    SEARCH_ENDPOINT   = module.postgres.host # the index is in the database
    DOCUMENTS_STORAGE = module.documents.bucket
    MODEL             = var.model
    EMBEDDING_MODEL   = var.embedding_model

    # Google's client library reads these two. The region, never global: that endpoint may use a
    # model anywhere in the world.
    GOOGLE_CLOUD_PROJECT  = local.project
    GOOGLE_CLOUD_LOCATION = var.context.boundary.region
  })
}

resource "google_project_service" "models" {
  project            = local.project
  service            = "aiplatform.googleapis.com"
  disable_on_destroy = false
}

# The app's own service account.
module "identity" {
  source  = "../../modules/workload-identity"
  context = var.context
  name    = var.name
}

# Calls models and nothing else. The role is made by gcp/boundary. Never roles/aiplatform.user: its
# custom jobs run as Google's service agent, which may reach every bucket of the project. Here
# rather than by the module, so that the tests see which role it is.
resource "google_project_iam_member" "models" {
  project = local.project
  role    = "projects/${local.project}/roles/factoryModelUser"
  member  = "serviceAccount:${module.identity.email}"
}

module "documents" {
  source  = "../../modules/object-store"
  context = var.context
  name    = "${var.name}-documents"
}

resource "google_storage_bucket_iam_member" "app" {
  bucket = module.documents.bucket
  role   = "roles/storage.objectViewer"
  member = "serviceAccount:${module.identity.email}"
}

# Reads, adds, replaces and deletes documents, with no right over the bucket. Old versions and soft delete
# keep what it deletes.
resource "google_storage_bucket_iam_member" "ingest" {
  for_each = toset(var.ingest_identities)

  bucket = module.documents.bucket
  role   = "roles/storage.objectUser"
  member = each.value
}

# Holds the search index. It can be made again from the documents, so it has the shortest backups
# and no standby.
module "postgres" {
  source            = "../../modules/postgres"
  context           = var.context
  name              = var.name
  size              = var.size
  backup_days       = 7
  high_availability = false
  client            = { email = module.identity.email }
  subnet_id         = local.subnet_id
  extensions        = ["vector"]
}

module "service" {
  source          = "../../modules/container-service"
  context         = var.context
  name            = var.name
  image           = var.image
  port            = var.port
  health_path     = var.health_path
  size            = var.size
  variables       = local.environment
  service_account = module.identity.email
  subnet_id       = local.subnet_id
  callers         = var.callers

  # So that the app does not start before it may use what it is told about.
  depends_on = [
    google_project_service.models,
    google_project_iam_member.models,
    google_storage_bucket_iam_member.app,
  ]
}

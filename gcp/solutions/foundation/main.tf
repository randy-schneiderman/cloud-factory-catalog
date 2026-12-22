locals {
  top = var.starting_point == "existing" ? var.org.parent_id : var.org.root_id

  # Every listed place and every place above one.
  paths = toset(flatten([for path in var.hierarchy :
  [for depth in range(length(split("/", path))) : join("/", slice(split("/", path), 0, depth + 1))]]))

  folders = merge(google_folder.level1, google_folder.level2, google_folder.level3,
  google_folder.level4, google_folder.level5)
}

# A place removed or renamed in the company spec stops the plan (prevent_destroy), before anything
# changes. Without it only the folder's deletion would be refused (deletion_protection), after the
# policies on it were already removed.
resource "google_folder" "level1" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 1])

  display_name        = each.key
  parent              = local.top
  deletion_protection = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_folder" "level2" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 2])

  display_name        = basename(each.key)
  parent              = google_folder.level1[dirname(each.key)].name
  deletion_protection = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_folder" "level3" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 3])

  display_name        = basename(each.key)
  parent              = google_folder.level2[dirname(each.key)].name
  deletion_protection = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_folder" "level4" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 4])

  display_name        = basename(each.key)
  parent              = google_folder.level3[dirname(each.key)].name
  deletion_protection = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "google_folder" "level5" {
  for_each = toset([for path in local.paths : path if length(split("/", path)) == 5])

  display_name        = basename(each.key)
  parent              = google_folder.level4[dirname(each.key)].name
  deletion_protection = true

  lifecycle {
    prevent_destroy = true
  }
}

locals {
  full = replace(var.pattern, "{resource}", var.name)
  base = var.compact ? replace(local.full, "/[^A-Za-z0-9]/", "") : local.full

  # The hash is of the full name, before anything is dropped or cut, so names that differ only
  # in what is lost stay apart.
  suffix = "${var.compact ? "" : "-"}${substr(sha256(local.full), 0, 6)}"

  # Room is left for the suffix: 7 characters, or 6 without the hyphen.
  cut = replace(substr(local.base, 0, var.max_length - length(local.suffix)), "/-+$/", "")
}

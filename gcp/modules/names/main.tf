locals {
  full  = replace(var.pattern, "{resource}", var.name)
  plain = var.compact ? replace(local.full, "/[^A-Za-z0-9]/", "") : local.full
  # Of the full name, so that names that differ only past the cut, or only in what compact drops,
  # stay different once cut.
  hash = substr(sha256(local.full), 0, 6)
  # A compact name has no hyphen before the hash, so it keeps one character more.
  cut  = replace(substr(local.plain, 0, var.max_length - (var.compact ? 6 : 7)), "/-+$/", "")
  long = "${local.cut}${var.compact ? "" : "-"}${local.hash}"
}

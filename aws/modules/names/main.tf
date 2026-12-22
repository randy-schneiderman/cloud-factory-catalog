locals {
  full  = replace(var.pattern, "{resource}", var.name)
  short = var.compact ? replace(local.full, "/[^A-Za-z0-9]/", "") : local.full
  # Of the full name, so that names which differ only in what is cut off or dropped stay apart.
  hash = substr(sha256(local.full), 0, 6)
  cut = format("%s%s%s",
    replace(substr(local.short, 0, max(var.max_length - (var.compact ? 6 : 7), 1)), "/-+$/", ""),
    var.compact ? "" : "-",
    local.hash,
  )
  value = length(local.short) <= var.max_length ? local.short : local.cut
}

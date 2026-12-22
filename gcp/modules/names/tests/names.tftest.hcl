variables {
  pattern    = "acme-orders-dev-{resource}"
  name       = "api"
  max_length = 30
}

run "short" {
  assert {
    condition     = output.value == "acme-orders-dev-api"
    error_message = "{resource} must be replaced by the name"
  }
}

run "exactly_the_limit" {
  variables {
    max_length = 19
  }

  assert {
    condition     = output.value == "acme-orders-dev-api"
    error_message = "a name that just fits must not be cut"
  }
}

# The boundary ID has 30 characters, so it is a project ID of the longest kind. The cut ends in a
# hyphen, which must be dropped.
run "account" {
  variables {
    pattern = "acme-customer-ordering-svc-dev-{resource}"
  }

  assert {
    condition     = can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", output.value))
    error_message = "the value must be a valid service account ID"
  }

  assert {
    condition     = output.value == "acme-customer-ordering-70bdb4"
    error_message = "too long: cut to max_length - 7, drop hyphens, add - and the full name's hash"
  }
}

run "every_trailing_hyphen" {
  variables {
    pattern    = "ab-----------{resource}"
    max_length = 14
  }

  assert {
    condition     = output.value == "ab-68edd8"
    error_message = "every trailing hyphen of the cut must be dropped"
  }
}

run "long_one" {
  variables {
    name = "orders-archive-one"
  }

  assert {
    condition     = output.value == "acme-orders-dev-orders-f0d8b1"
    error_message = "the hash must be of the full, uncut name"
  }
}

run "long_two" {
  variables {
    name = "orders-archive-two"
  }

  assert {
    condition     = output.value == "acme-orders-dev-orders-7807f3"
    error_message = "names that differ only at the end must stay different"
  }
}

run "compact" {
  variables {
    name       = "docs"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevdocs"
    error_message = "compact must keep only letters and digits"
  }
}

# The two below are alike once compacted and cut, so only the hash of the full name, taken before
# compacting, tells them apart.
run "compact_long_with_hyphen" {
  variables {
    name       = "a-b-long-resource"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevablon0516ec"
    error_message = "compact: cut to max_length - 6 and join the hash without a hyphen"
  }
}

run "compact_long_without_hyphen" {
  variables {
    name       = "ab-long-resource"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevablon02f5ba"
    error_message = "long compact names of a-b and ab must differ"
  }
}

run "keeps_the_case" {
  variables {
    pattern = "Acme-{resource}"
    name    = "Docs"
    compact = true
  }

  assert {
    condition     = output.value == "AcmeDocs"
    error_message = "the case of the input must be kept"
  }
}

run "pattern_without_resource" {
  command = plan

  variables {
    pattern = "acme-orders-dev"
  }

  expect_failures = [var.pattern]
}

run "no_room_for_a_hash" {
  command = plan

  variables {
    max_length = 7
  }

  expect_failures = [var.max_length]
}

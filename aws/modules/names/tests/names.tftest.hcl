run "short" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "api"
    max_length = 32
  }

  assert {
    condition     = output.value == "acme-orders-dev-api"
    error_message = "short names stay as they are"
  }
}

run "exactly_the_limit" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "api"
    max_length = 19
  }

  assert {
    condition     = output.value == "acme-orders-dev-api"
    error_message = "a name of exactly max_length is not cut"
  }
}

run "one_too_long" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "api"
    max_length = 18
  }

  assert {
    condition     = output.value == "acme-orders-322c57"
    error_message = "cut to max_length - 7, then '-' and 6 hex of the full name's SHA-256"
  }
}

# A boundary ID of 50 characters.
run "long" {
  variables {
    pattern    = "acme-ooooooooooooooooooooooooooooooooooooooooo-dev-{resource}"
    name       = "api"
    max_length = 32
  }

  assert {
    condition     = length(output.value) <= 32 && can(regex("-[0-9a-f]{6}$", output.value))
    error_message = "cut and hashed"
  }

  assert {
    condition     = output.value == "acme-oooooooooooooooooooo-95ae87"
    error_message = "the hash is of the full, uncut name"
  }
}

run "differs_only_at_the_end_one" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "a-very-long-resource-name-one"
    max_length = 32
  }

  assert {
    condition     = output.value == "acme-orders-dev-a-very-lo-669543"
    error_message = "the hash must cover the part that was cut off"
  }
}

run "differs_only_at_the_end_two" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "a-very-long-resource-name-two"
    max_length = 32
  }

  assert {
    condition     = output.value == "acme-orders-dev-a-very-lo-0bcea0"
    error_message = "the hash must cover the part that was cut off"
  }
}

run "cut_ends_in_hyphen" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "abcdefghij"
    max_length = 23
  }

  assert {
    condition     = output.value == "acme-orders-dev-11cb77"
    error_message = "trailing hyphens are dropped before the hash is added"
  }
}

run "compact_short" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "my_store.1"
    max_length = 32
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevmystore1"
    error_message = "compact keeps only letters and digits"
  }
}

run "compact_long_a_b" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "a-b-storage-account"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevabsto66356d" && length(output.value) == 24
    error_message = "cut to max_length - 6, hash of the name before compacting joined without a hyphen"
  }
}

run "compact_long_ab" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "ab-storage-account"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevabsto281a2b" && length(output.value) == 24
    error_message = "a-b and ab must not share a cut name"
  }
}

run "pattern_without_resource" {
  command = plan

  variables {
    pattern    = "acme-orders-dev"
    name       = "api"
    max_length = 32
  }

  expect_failures = [var.pattern]
}

run "limit_too_small_to_hash" {
  command = plan

  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "api"
    max_length = 7
  }

  expect_failures = [var.max_length]
}

run "short" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "docs"
    max_length = 63
  }

  assert {
    condition     = output.value == "acme-orders-dev-docs"
    error_message = "expected acme-orders-dev-docs, got ${output.value}"
  }
}

run "compact" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "docs"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevdocs"
    error_message = "expected acmeordersdevdocs, got ${output.value}"
  }
}

run "exactly_the_limit" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "docs"
    max_length = 20
  }

  assert {
    condition     = output.value == "acme-orders-dev-docs"
    error_message = "expected acme-orders-dev-docs, got ${output.value}"
  }
}

run "one_over_the_limit" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "docs"
    max_length = 19
  }

  assert {
    condition     = output.value == "acme-orders-125df6"
    error_message = "expected acme-orders-125df6, got ${output.value}"
  }
}

run "long_name" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
    max_length = 32
  }

  assert {
    condition     = output.value == "acme-orders-dev-aaaaaaaaa-72557b"
    error_message = "expected acme-orders-dev-aaaaaaaaa-72557b, got ${output.value}"
  }
}

run "cut_ends_in_hyphens" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "ab--cdefghijk"
    max_length = 27
  }

  assert {
    condition     = output.value == "acme-orders-dev-ab-b00c83"
    error_message = "expected acme-orders-dev-ab-b00c83, got ${output.value}"
  }
}

run "differs_at_the_end_one" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "reports-archive-one"
    max_length = 32
  }

  assert {
    condition     = output.value == "acme-orders-dev-reports-a-0a528b"
    error_message = "expected acme-orders-dev-reports-a-0a528b, got ${output.value}"
  }
}

run "differs_at_the_end_two" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "reports-archive-two"
    max_length = 32
  }

  assert {
    condition     = output.value == "acme-orders-dev-reports-a-7bfa9f"
    error_message = "expected acme-orders-dev-reports-a-7bfa9f, got ${output.value}"
  }
}

run "long_compact_a_b" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "a-b-long-enough"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevablona47623"
    error_message = "expected acmeordersdevablona47623, got ${output.value}"
  }
}

run "long_compact_ab" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "ab-long-enough"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevablonf01ecc"
    error_message = "expected acmeordersdevablonf01ecc, got ${output.value}"
  }
}

run "short_compact_a_b" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "a-b"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevab"
    error_message = "expected acmeordersdevab, got ${output.value}"
  }
}

run "short_compact_ab" {
  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "ab"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersdevab"
    error_message = "expected acmeordersdevab, got ${output.value}"
  }
}

run "long_compact" {
  variables {
    pattern    = "acme-orders-and-fulfilment-platform-for-the-wholesale-division-x-{resource}"
    name       = "docs"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "acmeordersandfulfia1bc6b"
    error_message = "expected acmeordersandfulfia1bc6b, got ${output.value}"
  }

  assert {
    condition     = can(regex("^[a-z0-9]{24}$", output.value))
    error_message = "a storage account name is 24 lower-case letters and digits at most"
  }
}

run "pattern_without_resource" {
  command = plan

  variables {
    pattern    = "acme-orders-dev"
    name       = "docs"
    max_length = 24
  }

  expect_failures = [var.pattern]
}

run "limit_too_small_for_the_hash" {
  command = plan

  variables {
    pattern    = "acme-orders-dev-{resource}"
    name       = "docs"
    max_length = 7
  }

  expect_failures = [var.max_length]
}

run "case_is_kept" {
  variables {
    pattern    = "Acme-Orders-{resource}"
    name       = "Docs"
    max_length = 24
    compact    = true
  }

  assert {
    condition     = output.value == "AcmeOrdersDocs"
    error_message = "expected AcmeOrdersDocs, got ${output.value}"
  }
}

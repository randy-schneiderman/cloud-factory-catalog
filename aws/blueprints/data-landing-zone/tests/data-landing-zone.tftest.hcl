mock_provider "aws" {
  source = "../../mocks"
}

variables {
  context = {
    boundary = {
      cloud    = "aws"
      id       = "acme-orders-dev"
      cloud_id = "222233334444"
      app      = "orders"
      env      = "dev"
      region   = "us-east-1"
    }
    naming     = { pattern = "acme-orders-dev-{resource}" }
    tags       = {}
    network    = null
    guardrails = {}
  }
}

run "defaults" {
  command = plan

  assert {
    condition     = output.landing_storage == "acme-orders-dev-data-landing-222233334444" && output.curated_storage == "acme-orders-dev-data-curated-222233334444" && output.warehouse == "acme-orders-dev-data"
    error_message = "the outputs name the two buckets and the readers' workgroup"
  }

  assert {
    condition     = aws_glue_catalog_database.this["landing"].name == "acme_orders_dev_data_landing" && aws_glue_catalog_database.this["curated"].name == "acme_orders_dev_data_curated" && length(aws_glue_catalog_database.this) == 2
    error_message = "two databases, named after the workgroup"
  }

  assert {
    condition     = aws_glue_catalog_database.this["landing"].location_uri == "s3://acme-orders-dev-data-landing-222233334444/" && aws_glue_catalog_database.this["curated"].location_uri == "s3://acme-orders-dev-data-curated-222233334444/"
    error_message = "each database lives in its own bucket"
  }

  assert {
    condition     = aws_athena_workgroup.this["read"].name == "acme-orders-dev-data" && aws_athena_workgroup.this["transform"].name == "acme-orders-dev-data.transform"
    error_message = "readers and transforms each have their own workgroup"
  }

  assert {
    condition = alltrue([for key, group in aws_athena_workgroup.this :
      group.configuration[0].enforce_workgroup_configuration &&
      group.configuration[0].bytes_scanned_cutoff_per_query == 107374182400 &&
      group.configuration[0].result_configuration[0].output_location == "s3://acme-orders-dev-data-query-results-222233334444/${key}/" &&
      group.configuration[0].result_configuration[0].expected_bucket_owner == "222233334444" &&
      group.configuration[0].result_configuration[0].encryption_configuration[0].encryption_option == "SSE_S3"
    ])
    error_message = "both workgroups enforce encrypted results in their own folder of the results bucket, and a scan limit"
  }

  assert {
    condition     = aws_athena_workgroup.this["read"].force_destroy && aws_athena_workgroup.this["transform"].force_destroy
    error_message = "a removal on purpose takes the workgroups' history and saved queries with it"
  }

  assert {
    condition     = aws_cloudwatch_log_group.lock.deletion_protection_enabled && aws_cloudwatch_log_group.lock.name == "acme-orders-dev-data.lock"
    error_message = "the lock is what a removal by mistake stops at"
  }

  assert {
    condition     = length(aws_iam_role_policy_attachment.ingest) + length(aws_iam_role_policy_attachment.transform) + length(aws_iam_role_policy_attachment.reader) == 0
    error_message = "nobody is granted anything by default"
  }
}

run "other_values" {
  command = plan

  variables {
    name           = "sales"
    query_limit_gb = 7
  }

  assert {
    condition     = aws_athena_workgroup.this["read"].configuration[0].bytes_scanned_cutoff_per_query == 7516192768 && output.warehouse == "acme-orders-dev-sales"
    error_message = "the settings are used"
  }
}

run "wired" {
  variables {
    name                 = "sales"
    archive_after_days   = 200
    query_limit_gb       = 7
    ingest_identities    = ["arn:aws:iam::222233334444:role/acme-web"]
    transform_identities = ["arn:aws:iam::222233334444:role/acme-dbt"]
    reader_identities    = ["arn:aws:iam::222233334444:role/acme-bi"]
  }
}

# What each list may do, as the whole document: one more action or resource fails.
run "policies" {
  command = plan

  assert {
    condition = jsondecode(aws_iam_policy.this["ingest"].policy).Statement == [
      { Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-landing-222233334444/*"] },
      { Effect = "Allow", Action = ["s3:GetBucketLocation"], Resource = ["arn:aws:s3:::acme-orders-dev-data-landing-222233334444"] },
    ]
    error_message = "ingest adds files to landing and does nothing else"
  }

  assert {
    condition = jsondecode(aws_iam_policy.this["transform"].policy).Statement == [
      { Effect = "Allow", Action = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"], Resource = ["arn:aws:s3:::acme-orders-dev-data-landing-222233334444", "arn:aws:s3:::acme-orders-dev-data-curated-222233334444"] },
      { Effect = "Allow", Action = ["s3:GetObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-landing-222233334444/*"] },
      { Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:DeleteObject", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-curated-222233334444/*"] },
      { Effect = "Allow", Action = ["glue:BatchGetPartition", "glue:GetDatabase", "glue:GetDatabases", "glue:GetPartition", "glue:GetPartitions", "glue:GetTable", "glue:GetTableVersion", "glue:GetTableVersions", "glue:GetTables", "glue:BatchCreatePartition", "glue:BatchDeletePartition", "glue:BatchDeleteTable", "glue:CreatePartition", "glue:CreateTable", "glue:DeletePartition", "glue:DeleteTable", "glue:DeleteTableVersion", "glue:UpdatePartition", "glue:UpdateTable"], Resource = ["arn:aws:glue:us-east-1:222233334444:catalog", "arn:aws:glue:us-east-1:222233334444:database/acme_orders_dev_data_landing", "arn:aws:glue:us-east-1:222233334444:table/acme_orders_dev_data_landing/*", "arn:aws:glue:us-east-1:222233334444:database/acme_orders_dev_data_curated", "arn:aws:glue:us-east-1:222233334444:table/acme_orders_dev_data_curated/*"] },
      { Effect = "Allow", Action = ["athena:BatchGetQueryExecution", "athena:GetQueryExecution", "athena:GetQueryResults", "athena:GetQueryResultsStream", "athena:GetQueryRuntimeStatistics", "athena:GetWorkGroup", "athena:ListQueryExecutions", "athena:StartQueryExecution", "athena:StopQueryExecution"], Resource = ["arn:aws:athena:us-east-1:222233334444:workgroup/acme-orders-dev-data.transform"] },
      { Effect = "Allow", Action = ["athena:GetDataCatalog", "athena:GetDatabase", "athena:GetTableMetadata", "athena:ListDatabases", "athena:ListTableMetadata"], Resource = ["arn:aws:athena:us-east-1:222233334444:datacatalog/AwsDataCatalog"] },
      { Effect = "Allow", Action = ["glue:GetDatabase", "glue:GetDatabases"], Resource = ["arn:aws:glue:us-east-1:222233334444:catalog", "arn:aws:glue:us-east-1:222233334444:database/default"] },
      { Effect = "Allow", Action = ["s3:GetBucketLocation", "s3:ListBucket", "s3:ListBucketMultipartUploads"], Resource = ["arn:aws:s3:::acme-orders-dev-data-query-results-222233334444"] },
      { Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-query-results-222233334444/transform/*"] },
      # The files of a CREATE TABLE AS SELECT would be deleted with the results.
      { Effect = "Deny", Action = ["s3:PutObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-query-results-222233334444/read/tables/*/*", "arn:aws:s3:::acme-orders-dev-data-query-results-222233334444/transform/tables/*/*"] },
    ]
    error_message = "transform reads landing, writes curated and the two databases' tables, and queries in its own workgroup, and nothing else"
  }

  assert {
    condition = jsondecode(aws_iam_policy.this["reader"].policy).Statement == [
      { Effect = "Allow", Action = ["s3:GetBucketLocation", "s3:ListBucket"], Resource = ["arn:aws:s3:::acme-orders-dev-data-curated-222233334444"] },
      { Effect = "Allow", Action = ["s3:GetObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-curated-222233334444/*"] },
      { Effect = "Allow", Action = ["glue:BatchGetPartition", "glue:GetDatabase", "glue:GetDatabases", "glue:GetPartition", "glue:GetPartitions", "glue:GetTable", "glue:GetTableVersion", "glue:GetTableVersions", "glue:GetTables"], Resource = ["arn:aws:glue:us-east-1:222233334444:catalog", "arn:aws:glue:us-east-1:222233334444:database/acme_orders_dev_data_curated", "arn:aws:glue:us-east-1:222233334444:table/acme_orders_dev_data_curated/*"] },
      { Effect = "Allow", Action = ["athena:BatchGetQueryExecution", "athena:GetQueryExecution", "athena:GetQueryResults", "athena:GetQueryResultsStream", "athena:GetQueryRuntimeStatistics", "athena:GetWorkGroup", "athena:ListQueryExecutions", "athena:StartQueryExecution", "athena:StopQueryExecution"], Resource = ["arn:aws:athena:us-east-1:222233334444:workgroup/acme-orders-dev-data"] },
      { Effect = "Allow", Action = ["athena:GetDataCatalog", "athena:GetDatabase", "athena:GetTableMetadata", "athena:ListDatabases", "athena:ListTableMetadata"], Resource = ["arn:aws:athena:us-east-1:222233334444:datacatalog/AwsDataCatalog"] },
      { Effect = "Allow", Action = ["glue:GetDatabase", "glue:GetDatabases"], Resource = ["arn:aws:glue:us-east-1:222233334444:catalog", "arn:aws:glue:us-east-1:222233334444:database/default"] },
      { Effect = "Allow", Action = ["s3:GetBucketLocation", "s3:ListBucketMultipartUploads"], Resource = ["arn:aws:s3:::acme-orders-dev-data-query-results-222233334444"] },
      { Effect = "Allow", Action = ["s3:ListBucket"], Resource = ["arn:aws:s3:::acme-orders-dev-data-query-results-222233334444"], Condition = { StringLike = { "s3:prefix" = ["read/*"] } } },
      { Effect = "Allow", Action = ["s3:AbortMultipartUpload", "s3:GetObject", "s3:ListMultipartUploadParts", "s3:PutObject"], Resource = ["arn:aws:s3:::acme-orders-dev-data-query-results-222233334444/read/*"] },
    ]
    error_message = "a reader reads curated, its tables and its own query results, and nothing else"
  }

  # A managed policy holds 6,144 characters, however many roles it is attached to.
  assert {
    condition     = alltrue([for policy in aws_iam_policy.this : length(policy.policy) <= 6144])
    error_message = "a policy is too long for AWS"
  }
}

# Twenty in each list, one of them twice, and the first of them in all three.
run "many" {
  command = plan

  variables {
    ingest_identities    = concat([for i in range(20) : "arn:aws:iam::222233334444:role/r${i}"], ["arn:aws:iam::222233334444:role/r0"])
    transform_identities = [for i in range(20) : "arn:aws:iam::222233334444:role/r${i}"]
    reader_identities    = [for i in range(20) : "arn:aws:iam::222233334444:role/r${i}"]
  }

  assert {
    condition     = length(aws_iam_role_policy_attachment.ingest) == 20 && length(aws_iam_role_policy_attachment.transform) == 20 && length(aws_iam_role_policy_attachment.reader) == 20
    error_message = "one attachment for each role of each list"
  }

  assert {
    condition     = aws_iam_role_policy_attachment.ingest["arn:aws:iam::222233334444:role/r7"].role == "r7" && aws_iam_role_policy_attachment.transform["arn:aws:iam::222233334444:role/r7"].role == "r7" && aws_iam_role_policy_attachment.reader["arn:aws:iam::222233334444:role/r7"].role == "r7"
    error_message = "the role is named by the last part of its ARN"
  }
}

run "each_list_its_own_policy" {
  state_key = "arns"

  override_resource {
    target = aws_iam_policy.this["ingest"]
    values = { arn = "arn:aws:iam::222233334444:policy/i" }
  }
  override_resource {
    target = aws_iam_policy.this["transform"]
    values = { arn = "arn:aws:iam::222233334444:policy/t" }
  }
  override_resource {
    target = aws_iam_policy.this["reader"]
    values = { arn = "arn:aws:iam::222233334444:policy/r" }
  }

  variables {
    ingest_identities    = ["arn:aws:iam::222233334444:role/a"]
    transform_identities = ["arn:aws:iam::222233334444:role/a"]
    reader_identities    = ["arn:aws:iam::222233334444:role/a"]
  }

  assert {
    condition     = aws_iam_role_policy_attachment.ingest["arn:aws:iam::222233334444:role/a"].policy_arn == "arn:aws:iam::222233334444:policy/i" && aws_iam_role_policy_attachment.transform["arn:aws:iam::222233334444:role/a"].policy_arn == "arn:aws:iam::222233334444:policy/t" && aws_iam_role_policy_attachment.reader["arn:aws:iam::222233334444:role/a"].policy_arn == "arn:aws:iam::222233334444:policy/r"
    error_message = "each list gets its own policy"
  }
}

run "another_account" {
  command = plan

  variables {
    ingest_identities    = ["arn:aws:iam::111122223333:role/a"]
    transform_identities = ["arn:aws:iam::111122223333:role/a"]
    reader_identities    = ["arn:aws:iam::111122223333:role/a"]
  }

  expect_failures = [var.ingest_identities, var.transform_identities, var.reader_identities]
}

run "factory_pattern" {
  command = plan

  variables {
    context = {
      boundary   = { cloud = "aws", id = "factory-x", cloud_id = "222233334444", app = "x", env = "dev", region = "us-east-1" }
      naming     = { pattern = "Factory-{resource}" }
      tags       = {}
      network    = null
      guardrails = {}
    }
  }

  expect_failures = [aws_iam_policy.this]
}

# A policy is longest with the longest names: a pattern that fills every name up to its limit, the
# longest setting and a long region. 6,144 characters is all a managed policy holds.
run "longest_names" {
  command = plan

  variables {
    name = "abcdefghij0123456789"
    context = {
      boundary = {
        cloud    = "aws"
        id       = "acme-orders-dev"
        cloud_id = "222233334444"
        app      = "orders"
        env      = "dev"
        region   = "ap-southeast-4"
      }
      naming     = { pattern = "acme-orders-department-of-long-names-and-more-of-them-until-every-limit-is-reached-{resource}-and-then-some-more-after-it" }
      tags       = {}
      network    = null
      guardrails = {}
    }
  }

  assert {
    condition     = length(aws_athena_workgroup.this["transform"].name) == 128 && alltrue([for policy in aws_iam_policy.this : length(policy.policy) <= 6144])
    error_message = "a policy is too long for AWS with the longest names"
  }
}

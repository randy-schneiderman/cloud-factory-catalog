# What the module must refuse. Each run changes one thing of a set that is accepted.

mock_provider "google" {
  source = "../../mocks"
}

variables {
  boundary = {
    id       = "acme-orders-dev"
    app      = "orders"
    env      = "dev"
    region   = "us-east1"
    place    = "workloads/nonprod"
    cloud_id = "acme-orders-dev"
  }
  deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  guardrails = {
    allowed_regions    = ["us-east1"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "local"
    required_tags      = []
  }
  log_destination = null
  tags            = {}
  network         = null
  state_bucket    = "acme-orders-dev-tfstate"
}

run "accepted" {
  command = plan

  assert {
    condition     = google_storage_bucket.state.name == "acme-orders-dev-tfstate"
    error_message = "the set the other runs change must be accepted"
  }
}

run "subject_without_ids" {
  command = plan

  variables {
    deploy_subject = "repo:acme/orders:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_id_not_a_number" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@76x:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_wildcard" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/*@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_with_a_quote" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders\" || true || \"@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_of_a_branch" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:ref:refs/heads/main:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_without_workflow" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_workflow_on_a_branch" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/heads/main:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

# A runner of the team's own could skip every check of the workflow.
run "subject_of_a_runner_of_ones_own" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:self-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_without_the_runner" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_with_more_after_it" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted:extra"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_with_more_before_it" {
  command = plan

  variables {
    deploy_subject = "xrepo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_of_another_environment" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7654321:environment:prod:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "subject_too_long_for_google" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/orders@7777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777777:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  }

  expect_failures = [var.deploy_subject]
}

run "cloud_id_not_a_project" {
  command = plan

  variables {
    boundary = { id = "acme-orders-dev", app = "orders", env = "dev", region = "us-east1", place = "workloads/nonprod", cloud_id = "projects/acme-orders-dev" }
  }

  expect_failures = [var.boundary]
}

run "region_not_a_region" {
  command = plan

  variables {
    boundary = { id = "acme-orders-dev", app = "orders", env = "dev", region = "us", place = "workloads/nonprod", cloud_id = "acme-orders-dev" }
  }

  expect_failures = [var.boundary]
}

run "bucket_with_a_quote" {
  command = plan

  variables {
    state_bucket = "acme-orders-dev\") || (\"a"
  }

  expect_failures = [var.state_bucket]
}

run "bucket_upper_case" {
  command = plan

  variables {
    state_bucket = "Acme-orders-dev-tfstate"
  }

  expect_failures = [var.state_bucket]
}

run "bucket_too_long" {
  command = plan

  variables {
    state_bucket = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  expect_failures = [var.state_bucket]
}

run "network_not_shared_vpc" {
  command = plan

  variables {
    network = { id = "shared-dev", subnets = [] }
  }

  expect_failures = [var.network]
}

run "subnet_of_another_project" {
  command = plan

  variables {
    network = { id = "projects/acme-network/global/networks/shared-dev", subnets = ["projects/acme-other/regions/us-east1/subnetworks/apps"] }
  }

  expect_failures = [var.network]
}

# What the module must refuse. Each run changes one thing of a set that is accepted.

mock_provider "azurerm" {
  source = "../../mocks"
}

mock_provider "time" {}

variables {
  boundary = {
    id       = "acme-orders-dev"
    app      = "orders"
    env      = "dev"
    region   = "eastus"
    place    = "workloads/nonprod"
    cloud_id = "33333333-3333-3333-3333-333333333333"
  }
  deploy_subject = "repo:acme@1234567/orders@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
  guardrails = {
    allowed_regions    = ["eastus"]
    public_ip          = "denied"
    public_storage     = "denied"
    identity_keys      = "denied"
    encryption_at_rest = "required"
    audit_logs         = "central"
    required_tags      = ["app", "owner", "environment", "cost_center"]
  }
  log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs"
  tags            = { app = "orders", owner = "team-orders", environment = "dev", cost_center = "cc-1" }
  network = {
    id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
    subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
  }
  state_bucket = "acmeordersdev6c353f"
}

run "accepted" {
  command = plan

  assert {
    condition     = azurerm_storage_account.state.name == "acmeordersdev6c353f"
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

run "subject_wildcard" {
  command = plan

  variables {
    deploy_subject = "repo:acme@1234567/*@7654321:environment:dev:job_workflow_ref:acme/cloud-factory/.github/workflows/app-deploy.yml@refs/tags/v0.2.0:runner_environment:github-hosted"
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

run "cloud_id_as_a_path" {
  command = plan

  variables {
    boundary = {
      id       = "acme-orders-dev"
      app      = "orders"
      env      = "dev"
      region   = "eastus"
      place    = "workloads/nonprod"
      cloud_id = "/subscriptions/33333333-3333-3333-3333-333333333333"
    }
    network = null
  }

  expect_failures = [var.boundary]
}

run "id_with_a_slash" {
  command = plan

  variables {
    boundary = {
      id       = "acme/orders"
      app      = "orders"
      env      = "dev"
      region   = "eastus"
      place    = "workloads/nonprod"
      cloud_id = "33333333-3333-3333-3333-333333333333"
    }
    network = null
  }

  expect_failures = [var.boundary]
}

run "id_too_long" {
  command = plan

  variables {
    boundary = {
      id       = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
      app      = "orders"
      env      = "dev"
      region   = "eastus"
      place    = "workloads/nonprod"
      cloud_id = "33333333-3333-3333-3333-333333333333"
    }
    network = null
  }

  expect_failures = [var.boundary]
}

run "region_display_name" {
  command = plan

  variables {
    boundary = {
      id       = "acme-orders-dev"
      app      = "orders"
      env      = "dev"
      region   = "East US"
      place    = "workloads/nonprod"
      cloud_id = "33333333-3333-3333-3333-333333333333"
    }
    network = null
  }

  expect_failures = [var.boundary]
}

run "state_bucket_with_hyphens" {
  command = plan

  variables {
    state_bucket = "acme-orders-dev"
  }

  expect_failures = [var.state_bucket]
}

run "state_bucket_too_long" {
  command = plan

  variables {
    state_bucket = "acmeordersdevelopment6c353f"
  }

  expect_failures = [var.state_bucket]
}

run "network_of_another_subscription" {
  command = plan

  variables {
    network = {
      id      = "/subscriptions/99999999-0000-0000-0000-00000000000a/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
      subnets = ["/subscriptions/99999999-0000-0000-0000-00000000000a/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
    }
  }

  expect_failures = [var.network]
}

run "network_by_name" {
  command = plan

  variables {
    network = {
      id      = "shared-dev"
      subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev/subnets/apps"]
    }
  }

  expect_failures = [var.network]
}

run "subnet_of_another_network" {
  command = plan

  variables {
    network = {
      id      = "/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev"
      subnets = ["/subscriptions/33333333-3333-3333-3333-333333333333/resourceGroups/network/providers/Microsoft.Network/virtualNetworks/shared-dev2/subnets/apps"]
    }
  }

  expect_failures = [var.network]
}

run "central_without_destination" {
  command = plan

  variables {
    log_destination = null
  }

  expect_failures = [var.log_destination]
}

run "destination_is_a_container" {
  command = plan

  variables {
    log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.Storage/storageAccounts/acmeauditlogs/blobServices/default/containers/logs"
  }

  expect_failures = [var.log_destination]
}

run "destination_is_a_workspace" {
  command = plan

  variables {
    log_destination = "/subscriptions/44444444-4444-4444-4444-444444444444/resourceGroups/audit/providers/Microsoft.OperationalInsights/workspaces/acme"
  }

  expect_failures = [var.log_destination]
}

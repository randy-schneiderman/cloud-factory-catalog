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
    network    = { id = "vpc-0a1b2c3d4e5f60718", subnets = ["subnet-0a1b2c3d4e5f60718", "subnet-0b1c2d3e4f5061728"] }
    guardrails = {}
  }
}

# What the solution hands to its role modules, which wiring.yaml compares. No module is overridden
# here, so that its resources are there to look into.
run "wired" {
  override_resource {
    target = module.instance_role.aws_iam_role.this
    values = { arn = "arn:aws:iam::222233334444:role/instance" }
  }

  variables {
    name = "build"
  }

  assert {
    condition     = output.instance_identity == "arn:aws:iam::222233334444:role/instance"
    error_message = "instance_identity is the role the VM runs as"
  }
}

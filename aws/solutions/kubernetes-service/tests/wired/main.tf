# For the run wired_deployer: the solution as the factory wires it to a role made in the same run,
# such as a vm-backup's instance_identity. The role's ARN is known only once the role is made.
variable "context" {
  type = any
}

resource "aws_iam_role" "runner" {
  name               = "acme-orders-dev-runner"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [] })
}

module "cluster" {
  source = "../.."

  context   = var.context
  deployers = [aws_iam_role.runner.arn]
}

output "cluster_name" {
  value = module.cluster.cluster_name
}

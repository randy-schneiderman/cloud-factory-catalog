# Values for what the simulated provider computes, shared by every aws item. The IDs are invented.
# 111122223333 is the management account (the test company's billing_id), 222233334444 an account
# the factory creates.
#
# Every bucket gets the same mocked ID and ARN, and every role the same ARN. An item with several
# of them must compare names (`bucket`, `name`), or give each its own with override_resource.

mock_data "aws_caller_identity" {
  defaults = {
    account_id = "111122223333"
    arn        = "arn:aws:sts::111122223333:assumed-role/FactoryAdmin/test"
    id         = "111122223333"
    user_id    = "AROAEXAMPLE:test"
  }
}

mock_data "aws_partition" {
  defaults = {
    partition  = "aws"
    dns_suffix = "amazonaws.com"
  }
}

mock_data "aws_region" {
  defaults = {
    id     = "us-east-1"
    name   = "us-east-1"
    region = "us-east-1"
  }
}

# The company's network. `availability_zone` is left out on purpose: each subnet then gets its own
# random one, so two subnets are in two zones. A test that needs the same zone, or a named one,
# overrides the data source.
mock_data "aws_subnet" {
  defaults = {
    vpc_id     = "vpc-0a1b2c3d4e5f60718"
    cidr_block = "10.0.0.0/24"
  }
}

mock_resource "aws_organizations_organizational_unit" {
  defaults = {
    id  = "ou-ab12-22222222"
    arn = "arn:aws:organizations::111122223333:ou/o-abcde12345/ou-ab12-22222222"
  }
}

mock_resource "aws_organizations_account" {
  defaults = {
    id  = "222233334444"
    arn = "arn:aws:organizations::111122223333:account/o-abcde12345/222233334444"
  }
}

mock_resource "aws_organizations_policy" {
  defaults = {
    id  = "p-abcd1234"
    arn = "arn:aws:organizations::111122223333:policy/o-abcde12345/service_control_policy/p-abcd1234"
  }
}

mock_resource "aws_s3_bucket" {
  defaults = {
    id  = "acme-orders-dev-data-222233334444"
    arn = "arn:aws:s3:::acme-orders-dev-data-222233334444"
  }
}

mock_resource "aws_iam_role" {
  defaults = {
    arn = "arn:aws:iam::222233334444:role/acme-orders-dev-mock"
  }
}

mock_resource "aws_iam_policy" {
  defaults = {
    id  = "arn:aws:iam::222233334444:policy/acme-orders-dev-mock"
    arn = "arn:aws:iam::222233334444:policy/acme-orders-dev-mock"
  }
}

mock_resource "aws_iam_openid_connect_provider" {
  defaults = {
    arn = "arn:aws:iam::222233334444:oidc-provider/token.actions.githubusercontent.com"
  }
}

# An organization has one Identity Center instance, in its home region.
mock_data "aws_ssoadmin_instances" {
  defaults = {
    arns               = ["arn:aws:sso:::instance/ssoins-0a1b2c3d4e5f6071"]
    identity_store_ids = ["d-0a1b2c3d4e"]
  }
}

mock_resource "aws_ssoadmin_permission_set" {
  defaults = {
    arn = "arn:aws:sso:::permissionSet/ssoins-0a1b2c3d4e5f6071/ps-0a1b2c3d4e5f6071"
  }
}

mock_resource "aws_security_group" {
  defaults = {
    id = "sg-0a1b2c3d4e5f60718"
  }
}

# The password itself is only in the secret, never here.
mock_resource "aws_db_instance" {
  defaults = {
    address = "acme-orders-dev-api.abcdefghijkl.us-east-1.rds.amazonaws.com"
    master_user_secret = [{
      kms_key_id    = "arn:aws:kms:us-east-1:222233334444:key/0a1b2c3d-0000-0000-0000-000000000000"
      secret_arn    = "arn:aws:secretsmanager:us-east-1:222233334444:secret:rds!db-0a1b2c3d-AbCdEf"
      secret_status = "active"
    }]
  }
}

mock_resource "aws_lb" {
  defaults = {
    arn      = "arn:aws:elasticloadbalancing:us-east-1:222233334444:loadbalancer/app/acme-orders-dev-api/0a1b2c3d4e5f6071"
    dns_name = "internal-acme-orders-dev-api-1234567890.us-east-1.elb.amazonaws.com"
  }
}

mock_resource "aws_lb_target_group" {
  defaults = {
    arn = "arn:aws:elasticloadbalancing:us-east-1:222233334444:targetgroup/acme-orders-dev-api/0a1b2c3d4e5f6071"
  }
}

mock_resource "aws_lb_listener" {
  defaults = {
    arn = "arn:aws:elasticloadbalancing:us-east-1:222233334444:listener/app/acme-orders-dev-api/0a1b2c3d4e5f6071/0a1b2c3d4e5f6071"
  }
}

mock_resource "aws_ecs_cluster" {
  defaults = {
    arn = "arn:aws:ecs:us-east-1:222233334444:cluster/acme-orders-dev-api"
  }
}

mock_resource "aws_ecs_task_definition" {
  defaults = {
    arn = "arn:aws:ecs:us-east-1:222233334444:task-definition/acme-orders-dev-api:1"
  }
}

# Canonical's public parameter with the newest Ubuntu image.
mock_data "aws_ssm_parameter" {
  defaults = {
    insecure_value = "ami-0123456789abcdef0"
  }
}

mock_resource "aws_instance" {
  defaults = {
    id         = "i-0123456789abcdef0"
    arn        = "arn:aws:ec2:us-east-1:222233334444:instance/i-0123456789abcdef0"
    private_ip = "10.0.0.10"
  }
}

mock_resource "aws_eks_cluster" {
  defaults = {
    arn      = "arn:aws:eks:us-east-1:222233334444:cluster/acme-orders-dev-cluster"
    endpoint = "https://0A1B2C3D4E5F60718293A4B5C6D7E8F9.gr7.us-east-1.eks.amazonaws.com"
  }
}

mock_resource "aws_s3vectors_vector_bucket" {
  defaults = {
    vector_bucket_arn = "arn:aws:s3vectors:us-east-1:222233334444:bucket/acme-orders-dev-mock"
  }
}

mock_resource "aws_s3vectors_index" {
  defaults = {
    index_arn = "arn:aws:s3vectors:us-east-1:222233334444:bucket/acme-orders-dev-mock/index/documents"
  }
}

mock_resource "aws_bedrockagent_knowledge_base" {
  defaults = {
    id  = "A1B2C3D4E5"
    arn = "arn:aws:bedrock:us-east-1:222233334444:knowledge-base/A1B2C3D4E5"
  }
}

mock_resource "aws_bedrockagent_data_source" {
  defaults = {
    data_source_id = "F6G7H8J9K0"
  }
}

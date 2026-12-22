# Values for what the simulated provider computes, shared by every aws item. The IDs are invented.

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
    id  = "111122223333"
    arn = "arn:aws:organizations::111122223333:account/o-abcde12345/111122223333"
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
    id  = "acme-orders-dev-data-111122223333"
    arn = "arn:aws:s3:::acme-orders-dev-data-111122223333"
  }
}

mock_resource "aws_iam_role" {
  defaults = {
    arn = "arn:aws:iam::111122223333:role/acme-orders-dev-mock"
  }
}

mock_resource "aws_iam_policy" {
  defaults = {
    id  = "arn:aws:iam::111122223333:policy/acme-orders-dev-mock"
    arn = "arn:aws:iam::111122223333:policy/acme-orders-dev-mock"
  }
}

mock_resource "aws_iam_openid_connect_provider" {
  defaults = {
    arn = "arn:aws:iam::111122223333:oidc-provider/token.actions.githubusercontent.com"
  }
}

# The collector's push consume grant (TIQ-680). Terraform only: the queue
# ARN is computed, so the override must apply at plan (override_during),
# which OpenTofu does not accept; push_grant.tofutest.hcl is its twin.

mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { name = "us-west-2", region = "us-west-2" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws", dns_suffix = "amazonaws.com" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "111122223333" }
  }
  mock_data "aws_vpc" {
    defaults = { cidr_block = "10.0.0.0/16" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{}" }
  }

  # OpenTofu validates ARN arguments against mocked values: give the
  # resources whose ARNs other resources take ARN-shaped defaults.
  mock_resource "aws_sns_topic" {
    defaults = { arn = "arn:aws:sns:us-west-2:111122223333:mock" }
  }
  mock_resource "aws_sqs_queue" {
    defaults = { arn = "arn:aws:sqs:us-west-2:111122223333:mock", url = "https://sqs.us-west-2.amazonaws.com/111122223333/mock" }
  }
  mock_resource "aws_lb" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111122223333:loadbalancer/net/mock/0123456789abcdef" }
  }
  mock_resource "aws_lb_target_group" {
    defaults = { arn = "arn:aws:elasticloadbalancing:us-west-2:111122223333:targetgroup/mock/0123456789abcdef" }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::111122223333:role/mock" }
  }
  mock_resource "aws_iam_instance_profile" {
    defaults = { arn = "arn:aws:iam::111122223333:instance-profile/mock" }
  }
  mock_resource "aws_cloudwatch_event_rule" {
    defaults = { arn = "arn:aws:events:us-west-2:111122223333:rule/mock" }
  }
  mock_resource "aws_secretsmanager_secret" {
    defaults = { arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:mock-AbCdEf" }
  }
  mock_resource "aws_ecs_cluster" {
    defaults = { arn = "arn:aws:ecs:us-west-2:111122223333:cluster/mock" }
  }
  mock_resource "aws_service_discovery_service" {
    defaults = { arn = "arn:aws:servicediscovery:us-west-2:111122223333:service/srv-mock" }
  }
  mock_resource "aws_launch_template" {
    defaults = { id = "lt-0123456789abcdef0", arn = "arn:aws:ec2:us-west-2:111122223333:launch-template/lt-0123456789abcdef0" }
  }
  mock_resource "aws_kms_key" {
    defaults = { arn = "arn:aws:kms:us-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = { arn = "arn:aws:s3:::mock" }
  }
}

variables {
  vpc_id             = "vpc-0123456789abcdef0"
  private_subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  tenant_id          = "acme"
  image_registry     = "111122223333.dkr.ecr.us-west-2.amazonaws.com"
  tls_mode           = "self_signed"
}

run "push_consume_grant" {
  command = plan

  override_resource {
    target          = module.connector_push[0].aws_sqs_queue.push
    override_during = plan
    values = {
      arn = "arn:aws:sqs:us-west-2:111122223333:tokeniq-connector-push"
      url = "https://sqs.us-west-2.amazonaws.com/111122223333/tokeniq-connector-push"
    }
  }

  variables {
    connector_push = {
      codepipeline = { aws_source = "aws.codepipeline" }
    }
  }

  assert {
    condition = jsondecode(module.services.collector_connector_push_policy[0]).Statement == [
      {
        Effect   = "Allow"
        Action   = ["sqs:ReceiveMessage", "sqs:DeleteMessage", "sqs:GetQueueAttributes"]
        Resource = "arn:aws:sqs:us-west-2:111122223333:tokeniq-connector-push"
      }
    ]
    error_message = "The collector may only consume the push queue."
  }
}


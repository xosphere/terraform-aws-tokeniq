# Plan-only tests for connector_egress_hosts (TIQ-760): each running
# connection's API host as the runner picks it (tokeniq-platform
# Spec.BaseURLFor): built from a setting for zendesk and salesforce, the
# base_url host, datadog's site, else the connector's default. The AWS
# provider is mocked: nothing is created and no credentials are needed.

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

run "hosts_from_settings_and_defaults" {
  command = plan

  variables {
    connectors = {
      zendesk = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/zendesk-AbCdEf"
        settings   = { subdomain = "Acme" }
      }
      salesforce = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/salesforce-AbCdEf"
        settings   = { my_domain = "acme" }
      }
      sf_sandbox = {
        connector  = "salesforce"
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/sf-sandbox-AbCdEf"
        settings   = { my_domain = "acme--dev.sandbox" }
      }
      datadog = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/datadog-AbCdEf"
      }
      datadog_eu = {
        connector  = "datadog"
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/datadog-eu-AbCdEf"
        settings   = { site = "datadoghq.eu" }
      }
      pagerduty = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/pagerduty-AbCdEf"
      }
      pagerduty_eu = {
        connector  = "pagerduty"
        base_url   = "https://api.eu.pagerduty.com"
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/pagerduty-eu-AbCdEf"
      }
      hubspot = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/hubspot-AbCdEf"
      }
      jira = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/jira-AbCdEf"
        settings   = { cloud_id = "11111111-2222-3333-4444-555555555555" }
      }
      jira_service_management = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/jsm-AbCdEf"
        settings   = { cloud_id = "11111111-2222-3333-4444-555555555555" }
      }
      google_drive = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/google-drive-AbCdEf"
      }
      docusign = {
        base_url   = "https://na3.docusign.net"
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/docusign-AbCdEf"
      }
      zendesk_off = {
        connector  = "zendesk"
        enabled    = false
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/zendesk-off-AbCdEf"
        settings   = { subdomain = "other" }
      }
    }
  }

  assert {
    condition = output.connector_egress_hosts == {
      zendesk                 = "acme.zendesk.com"
      salesforce              = "acme.my.salesforce.com"
      sf_sandbox              = "acme--dev.sandbox.my.salesforce.com"
      datadog                 = "api.datadoghq.com"
      datadog_eu              = "api.datadoghq.eu"
      pagerduty               = "api.pagerduty.com"
      pagerduty_eu            = "api.eu.pagerduty.com"
      hubspot                 = "api.hubapi.com"
      jira                    = "api.atlassian.com"
      jira_service_management = "api.atlassian.com"
      google_drive            = "www.googleapis.com"
      docusign                = "na3.docusign.net"
    }
    error_message = "Egress hosts must follow each connector's settings, base_url and default as the runner does."
  }
}

run "setting_host_ignores_base_url_and_warns" {
  command = plan

  # The runner refuses base_url on zendesk and salesforce, and needs the
  # host setting: both are flagged.
  expect_failures = [check.connectors_setting_hosts]

  variables {
    connectors = {
      zendesk = {
        base_url   = "https://support.acme.example"
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/zendesk-AbCdEf"
        settings   = { subdomain = "acme" }
      }
      salesforce = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/salesforce-AbCdEf"
      }
    }
  }

  assert {
    condition     = output.connector_egress_hosts == { zendesk = "acme.zendesk.com", salesforce = "" }
    error_message = "zendesk and salesforce hosts come from their settings only; an unset setting gives no host."
  }
}

# Plan-only tests for github_connector (TIQ-748): the optional `github`
# connection built from the git collector's GitHub App, reusing its key
# secret with a task-role grant on that one secret. The AWS provider is
# mocked: nothing is created and no credentials are needed (terraform test).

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
  # The git collector's GitHub App, as an existing deployment sets it.
  git_github_backfill_enabled           = true
  git_github_app_id                     = "123456"
  git_github_app_private_key_secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"

  vpc_id             = "vpc-0123456789abcdef0"
  private_subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  tenant_id          = "acme"
  image_registry     = "111122223333.dkr.ecr.us-west-2.amazonaws.com"
  tls_mode           = "self_signed"
}

run "off_by_default_sets_nothing" {
  command = plan

  assert {
    condition     = output.connectors_env == ""
    error_message = "github_connector must default off: no TOKENIQ_CONNECTORS."
  }
  assert {
    condition     = length(module.services.collector_connector_policy) == 0
    error_message = "github_connector off must add no task-role grant on the App key."
  }
  assert {
    condition     = output.connector_egress_hosts == {}
    error_message = "github_connector off must add no egress host."
  }
}

# Off, an existing connectors config renders exactly as before.
run "off_leaves_connectors_unchanged" {
  command = plan

  variables {
    connectors = {
      trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf" }
    }
  }

  assert {
    condition     = output.connectors_env == "{\"trello\":{\"enabled\":true,\"secret_arn\":\"arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf\"}}"
    error_message = "github_connector off must not change the connectors rendering."
  }
  assert {
    condition = jsondecode(module.services.collector_connector_policy[0]).Statement == [
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = ["arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf"]
      },
    ]
    error_message = "github_connector off must not add the App key to the task-role grant."
  }
}

run "enabled_reuses_the_app_key" {
  command = plan

  variables {
    github_connector = {
      enabled = true
      org     = "acme"
    }
  }

  assert {
    condition = jsondecode(output.connectors_env) == {
      github = {
        enabled    = true
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"
        settings   = { org = "acme", app_id = "123456" }
      }
    }
    error_message = "github_connector must render a github connection with the App's key secret, org and app_id."
  }
  assert {
    condition = jsondecode(module.services.collector_connector_policy[0]).Statement == [
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = ["arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"]
      },
    ]
    error_message = "The task role must get GetSecretValue on the App key secret only: no write, no KMS."
  }
  assert {
    condition     = output.connector_egress_hosts == { github = "api.github.com" }
    error_message = "The github connection calls api.github.com."
  }
}

run "enabled_with_settings_and_other_connectors" {
  command = plan

  variables {
    connectors = {
      trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf" }
    }
    github_connector = {
      enabled                 = true
      org                     = "acme"
      base_url                = "https://github.acme.example/api/v3"
      interval                = "15m"
      repos                   = ["acme/api", "acme/web"]
      production_environments = ["production"]
      change_failure          = ["failure", "error", "rollback"]
      backfill_from           = "2026-01-01T00:00:00Z"
    }
  }

  assert {
    condition = jsondecode(output.connectors_env).github == {
      enabled    = true
      secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"
      base_url   = "https://github.acme.example/api/v3"
      interval   = "15m"
      settings = {
        org                     = "acme"
        app_id                  = "123456"
        repos                   = ["acme/api", "acme/web"]
        production_environments = ["production"]
        change_failure          = ["failure", "error", "rollback"]
        backfill_from           = "2026-01-01T00:00:00Z"
      }
    }
    error_message = "Optional settings must render only when set, lists as lists."
  }
  assert {
    condition = jsondecode(module.services.collector_connector_policy[0]).Statement[0].Resource == [
      "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf",
      "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf",
    ]
    error_message = "The App key joins the other connections' secrets in the one read statement."
  }
  assert {
    condition     = output.connector_egress_hosts == { github = "github.acme.example", trello = "api.trello.com" }
    error_message = "A GitHub Enterprise Server base_url sets the egress host."
  }
}

run "enabled_kms_key_is_scoped_to_the_app_key" {
  command = plan

  variables {
    github_connector = {
      enabled     = true
      org         = "acme"
      kms_key_arn = "arn:aws:kms:us-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    }
  }

  assert {
    condition = jsondecode(module.services.collector_connector_policy[0]).Statement == [
      {
        Effect   = "Allow"
        Action   = "secretsmanager:GetSecretValue"
        Resource = ["arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"]
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt"]
        Resource = "arn:aws:kms:us-west-2:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
        Condition = {
          StringEquals = {
            "kms:ViaService"                  = "secretsmanager.us-west-2.amazonaws.com"
            "kms:EncryptionContext:SecretARN" = ["arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"]
          }
        }
      },
    ]
    error_message = "The KMS grant must be Decrypt only, on that key, through Secrets Manager, for the App key secret only."
  }
  assert {
    condition     = !can(jsondecode(output.connectors_env).github.kms_key_arn)
    error_message = "kms_key_arn drives IAM only; the runner rejects it as a field."
  }
}

# The connection works without the git backfill: the App ID and key are
# what it needs.
run "enabled_without_git_backfill" {
  command = plan

  variables {
    git_github_backfill_enabled = false
    github_connector            = { enabled = true, org = "acme" }
  }

  assert {
    condition     = jsondecode(output.connectors_env).github.secret_arn == "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"
    error_message = "github_connector must not depend on the git backfill."
  }
}

# Disabled with stray settings: still nothing.
run "disabled_with_settings_sets_nothing" {
  command = plan

  variables {
    github_connector = { enabled = false, org = "acme", repos = ["acme/api"] }
  }

  assert {
    condition     = output.connectors_env == "" && length(module.services.collector_connector_policy) == 0
    error_message = "enabled = false must add nothing."
  }
}

run "rejects_missing_org" {
  command = plan
  variables {
    github_connector = { enabled = true }
  }
  expect_failures = [var.github_connector]
}

run "rejects_missing_app_id" {
  command = plan
  variables {
    git_github_backfill_enabled = false
    git_github_app_id           = ""
    github_connector            = { enabled = true, org = "acme" }
  }
  expect_failures = [var.github_connector]
}

run "rejects_partial_key_secret_arn" {
  command = plan
  variables {
    git_github_app_private_key_secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key"
    github_connector                      = { enabled = true, org = "acme" }
  }
  expect_failures = [var.github_connector]
}

run "rejects_both_github_connections" {
  command = plan
  variables {
    connectors       = { github = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf" } }
    github_connector = { enabled = true, org = "acme" }
  }
  expect_failures = [var.github_connector]
}

run "rejects_kms_key_in_another_region" {
  command = plan
  variables {
    github_connector = {
      enabled     = true
      org         = "acme"
      kms_key_arn = "arn:aws:kms:eu-west-1:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    }
  }
  expect_failures = [var.github_connector]
}

run "rejects_kms_alias" {
  command = plan
  variables {
    github_connector = {
      enabled     = true
      org         = "acme"
      kms_key_arn = "arn:aws:kms:us-west-2:111122223333:alias/github"
    }
  }
  expect_failures = [var.github_connector]
}

run "rejects_bad_interval" {
  command = plan
  variables {
    github_connector = { enabled = true, org = "acme", interval = "30s" }
  }
  expect_failures = [var.github_connector]
}

run "rejects_http_base_url" {
  command = plan
  variables {
    github_connector = { enabled = true, org = "acme", base_url = "http://github.acme.example/api/v3" }
  }
  expect_failures = [var.github_connector]
}

# Without github_connector, a hand-written connection pointing at the App key
# already gets the task-role read (TIQ-680's per-connection grant).
run "manual_github_connection_is_granted" {
  command = plan

  variables {
    connectors = {
      github = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"
        settings   = { org = "acme", app_id = "123456" }
      }
    }
  }

  assert {
    condition     = jsondecode(module.services.collector_connector_policy[0]).Statement[0].Resource == ["arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/github-app-key-AbCdEf"]
    error_message = "A connectors.github entry on the App key must get the task-role read."
  }
}

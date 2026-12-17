# Plan-only tests for the connectors variable (TIQ-680): rendering to the
# runner's TOKENIQ_CONNECTORS shape, the collector task-role grants, the
# optional EventBridge push, and input validation. The AWS provider is
# mocked (random and tls run locally): nothing is created and no credentials
# are needed (terraform test).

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

run "no_connectors_sets_nothing" {
  command = plan

  assert {
    condition     = output.connectors_env == ""
    error_message = "No connectors must render no TOKENIQ_CONNECTORS."
  }
  assert {
    condition     = length(module.services.collector_connector_policy) == 0
    error_message = "No connectors must grant nothing."
  }
}

run "renders_runner_shape_and_grants" {
  command = plan

  # cloudwatch is identity-only: left out, with a warning (TIQ-710).
  expect_failures = [check.connectors_identity_pending]

  variables {
    connectors = {
      trello = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf"
        interval   = "15m"
        settings = {
          boards         = ["5f1a0000000000000000000a"]
          list_states    = { Done = "qualified", "Won't do" = "scrap" }
          archived_state = "scrap"
        }
      }
      jira_eu = {
        connector            = "jira"
        base_url             = "https://acme-eu.atlassian.net"
        secret_arn           = "arn:aws:secretsmanager:eu-west-1:111122223333:secret:tokeniq/jira-eu-123456"
        kms_key_arn          = "arn:aws:kms:eu-west-1:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
        rotate_refresh_token = true
      }
      linear = {
        enabled    = false
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/linear-ZyXwVu"
      }
      cloudwatch = {
        role_arn = "arn:aws:iam::111122223333:role/tokeniq-connector-read"
      }
    }
  }

  assert {
    condition = jsondecode(output.connectors_env) == {
      trello = {
        enabled    = true
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf"
        interval   = "15m"
        settings = {
          boards         = ["5f1a0000000000000000000a"]
          list_states    = { Done = "qualified", "Won't do" = "scrap" }
          archived_state = "scrap"
        }
      }
      jira_eu = {
        enabled    = true
        connector  = "jira"
        base_url   = "https://acme-eu.atlassian.net"
        secret_arn = "arn:aws:secretsmanager:eu-west-1:111122223333:secret:tokeniq/jira-eu-123456"
      }
      linear = {
        enabled    = false
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/linear-ZyXwVu"
      }
    }
    error_message = "TOKENIQ_CONNECTORS must hold only the runner's ConnectionConfig fields."
  }

  assert {
    condition = jsondecode(module.services.collector_connector_policy[0]).Statement == [
      {
        Effect = "Allow"
        Action = "secretsmanager:GetSecretValue"
        Resource = [
          "arn:aws:secretsmanager:eu-west-1:111122223333:secret:tokeniq/jira-eu-123456",
          "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello-AbCdEf",
        ]
      },
      {
        Effect   = "Allow"
        Action   = ["secretsmanager:PutSecretValue", "secretsmanager:UpdateSecretVersionStage"]
        Resource = ["arn:aws:secretsmanager:eu-west-1:111122223333:secret:tokeniq/jira-eu-123456"]
      },
      {
        Effect   = "Allow"
        Action   = ["kms:Decrypt", "kms:GenerateDataKey"]
        Resource = "arn:aws:kms:eu-west-1:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
        Condition = {
          StringEquals = {
            "kms:ViaService"                  = "secretsmanager.eu-west-1.amazonaws.com"
            "kms:EncryptionContext:SecretARN" = ["arn:aws:secretsmanager:eu-west-1:111122223333:secret:tokeniq/jira-eu-123456"]
          }
        }
      },
    ]
    error_message = "The collector task role must get exactly the running connections' secrets."
  }

  assert {
    condition     = output.connector_egress_hosts == { trello = "api.trello.com", jira_eu = "acme-eu.atlassian.net" }
    error_message = "Egress hosts must cover the polling connections."
  }

  assert {
    condition     = output.connector_push_queue_url == "" && length(module.connector_push) == 0
    error_message = "connector_push must default off."
  }
}

run "push_plumbing" {
  command = plan

  variables {
    connector_push = {
      pagerduty = {
        partner_event_source = "aws.partner/pagerduty.com/acme/tokeniq"
      }
      codepipeline = {
        aws_source   = "aws.codepipeline"
        detail_types = ["CodePipeline Pipeline Execution State Change"]
      }
    }
  }

  assert {
    condition     = module.connector_push[0].rule_buses["pagerduty"] == "aws.partner/pagerduty.com/acme/tokeniq"
    error_message = "A partner rule must sit on its partner bus."
  }
  assert {
    condition     = jsondecode(module.connector_push[0].rule_patterns["codepipeline"]) == { source = ["aws.codepipeline"], "detail-type" = ["CodePipeline Pipeline Execution State Change"] }
    error_message = "AWS-native rule pattern must match the source and detail types."
  }
  assert {
    condition     = length(module.services.collector_connector_push_policy) == 1
    error_message = "The collector must get the push queue consume grant."
  }
}

run "rejects_unknown_attribute" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", scopes = ["read"] } }
  }
  expect_failures = [var.connectors]
}

run "rejects_partial_secret_arn" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:tokeniq/trello" } }
  }
  expect_failures = [var.connectors]
}

run "rejects_enabled_without_credentials" {
  command = plan
  variables {
    connectors = { trello = { settings = { boards = ["x"] } } }
  }
  expect_failures = [var.connectors]
}

run "rejects_bad_name" {
  command = plan
  variables {
    connectors = { Trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf" } }
  }
  expect_failures = [var.connectors]
}

run "rejects_nested_settings" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", settings = { boards = [["x"]] } } }
  }
  expect_failures = [var.connectors]
}

run "rejects_rotate_without_secret" {
  command = plan
  variables {
    connectors = { jira = { role_arn = "arn:aws:iam::111122223333:role/r", rotate_refresh_token = true } }
  }
  expect_failures = [var.connectors]
}

run "rejects_kms_key_in_another_region" {
  command = plan
  variables {
    connectors = { jira = {
      secret_arn  = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf"
      kms_key_arn = "arn:aws:kms:eu-west-1:111122223333:key/1234abcd-12ab-34cd-56ef-1234567890ab"
    } }
  }
  expect_failures = [var.connectors]
}

run "rejects_bad_interval" {
  command = plan
  variables {
    connectors = { jira = {
      secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf"
      interval   = "15 minutes"
    } }
  }
  expect_failures = [var.connectors]
}

run "rejects_http_base_url" {
  command = plan
  variables {
    connectors = { jira = {
      secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf"
      base_url   = "http://jira.example.com"
    } }
  }
  expect_failures = [var.connectors]
}

run "rejects_push_with_both_sources" {
  command = plan
  variables {
    connector_push = { x = { partner_event_source = "aws.partner/x.com/a", aws_source = "aws.codebuild" } }
  }
  expect_failures = [var.connector_push]
}

run "settings_keep_their_shape" {
  command = plan

  variables {
    connectors = {
      trello = {
        secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf"
        settings   = { boards = [], list_states = {}, archived_state = "scrap", n = 5 }
      }
    }
  }

  assert {
    condition     = output.connectors_env == "{\"trello\":{\"enabled\":true,\"secret_arn\":\"arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf\",\"settings\":{\"archived_state\":\"scrap\",\"boards\":[],\"list_states\":{},\"n\":\"5\"}}}"
    error_message = "Empty lists stay lists, empty maps stay maps, and scalars become strings."
  }
}

# The secret and its key are created in the caller's root: their ARNs are
# unknown at plan, and every count must still be known.
run "secret_created_in_same_root_plans" {
  command = plan

  module {
    source = "./tests/fixtures/same-root-secret"
  }

  variables {
    rotate = true
  }
}

# The push module on its own, applied against the mock: the queue and DLQ
# policies admit only the module's rules.
run "push_queue_policies_apply" {
  command = apply

  module {
    source = "./modules/connector-push"
  }

  variables {
    name_prefix = "tokeniq"
    sources = {
      codepipeline = { aws_source = "aws.codepipeline" }
    }
  }

  assert {
    condition = jsondecode(output.queue_policy).Statement == [
      {
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = "arn:aws:sqs:us-west-2:111122223333:mock"
        Condition = { ArnEquals = { "aws:SourceArn" = ["arn:aws:events:us-west-2:111122223333:rule/mock"] } }
      }
    ]
    error_message = "Only the module's rules may send to the push queue."
  }
  assert {
    condition     = jsondecode(output.dlq_policy).Statement[0].Condition.ArnEquals["aws:SourceArn"] == ["arn:aws:events:us-west-2:111122223333:rule/mock"]
    error_message = "Only the module's rules may dead-letter into the DLQ."
  }
}

run "rejects_explicit_null_secret_arn" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = null, role_arn = "arn:aws:iam::111122223333:role/r" } }
  }
  expect_failures = [var.connectors]
}

run "rejects_list_settings" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", settings = ["a", "b"] } }
  }
  expect_failures = [var.connectors]
}

run "rejects_interval_under_a_minute" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", interval = "5s" } }
  }
  expect_failures = [var.connectors]
}

run "rejects_zero_minute_interval" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", interval = "0h0m30s" } }
  }
  expect_failures = [var.connectors]
}

run "accepts_second_intervals_of_a_minute_or_more" {
  command = plan
  variables {
    connectors = {
      trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", interval = "60s" }
      linear = { connector = "linear", secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:l-AbCdEf", interval = "90s" }
    }
  }
}

run "accepts_minute_intervals_and_null_enabled" {
  command = plan
  variables {
    connectors = {
      trello = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:t-AbCdEf", interval = "1m", enabled = null }
      linear = { secret_arn = "arn:aws:secretsmanager:us-west-2:111122223333:secret:l-AbCdEf", interval = "1h30m15s" }
    }
  }
  assert {
    condition     = jsondecode(output.connectors_env).trello.enabled == true
    error_message = "enabled = null must mean the default (true)."
  }
}

run "rejects_secret_in_another_partition" {
  command = plan
  variables {
    connectors = { trello = { secret_arn = "arn:aws-us-gov:secretsmanager:us-gov-west-1:111122223333:secret:t-AbCdEf" } }
  }
  expect_failures = [var.connectors]
}

run "rejects_long_name_prefix_with_push" {
  command = plan
  variables {
    name_prefix    = "a-very-long-prefix-x"
    connector_push = { codepipeline_events_for_deploys = { aws_source = "aws.codepipeline" } }
  }
  expect_failures = [var.connector_push]
}

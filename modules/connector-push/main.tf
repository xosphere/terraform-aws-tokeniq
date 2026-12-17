# --- Connector push: EventBridge -> SQS (TIQ-680, ruling F2) ---
# Optional push for connectors. A partner (PagerDuty, Datadog, Zendesk, ...)
# delivers to a partner event source in this account, which needs its own
# partner event bus (named after the source); AWS services (CodePipeline,
# CodeBuild, CloudWatch alarms, ...) emit on the default bus. One rule per
# source routes matching events to a single queue the collector reads.
# Polling stays the reconciler: push only shortens latency.
#
# The runner's consumer is a later card (TIQ-694). Until it ships the queue
# fills and messages expire after its retention. Partner payloads can carry
# content (titles, descriptions); the consumer drops it and it never leaves
# the customer account.

locals {
  partner_sources = { for k, s in var.sources : k => s if s.partner_event_source != null }
  created_buses   = { for k, s in local.partner_sources : k => s if s.create_partner_event_bus }
}

# Associates the partner event source with a bus of the same name. The
# partner must have created the source in this account first (the vendor's
# EventBridge integration setup), or this fails with ResourceNotFound.
resource "aws_cloudwatch_event_bus" "partner" {
  for_each = local.created_buses

  name              = each.value.partner_event_source
  event_source_name = each.value.partner_event_source
}

resource "aws_cloudwatch_event_rule" "source" {
  for_each = var.sources

  name        = "${var.name_prefix}-connector-push-${each.key}"
  description = "Route ${coalesce(each.value.partner_event_source, each.value.aws_source)} events to the TokenIQ connector push queue${each.value.connection == null ? "" : " (connection ${each.value.connection})"}."

  # A partner source's events arrive only on its partner bus; AWS service
  # events on the default bus (null).
  event_bus_name = each.value.partner_event_source == null ? null : (
    each.value.create_partner_event_bus ? aws_cloudwatch_event_bus.partner[each.key].name : each.value.partner_event_source
  )

  event_pattern = jsonencode(merge(
    { source = [coalesce(each.value.partner_event_source, each.value.aws_source)] },
    length(each.value.detail_types) == 0 ? {} : { "detail-type" = each.value.detail_types },
  ))

  lifecycle {
    precondition {
      condition     = length("${var.name_prefix}-connector-push-${each.key}") <= 64
      error_message = "EventBridge rule names must fit in 64 characters; shorten name_prefix or the source name."
    }
  }
}

resource "aws_cloudwatch_event_target" "source" {
  for_each = var.sources

  rule           = aws_cloudwatch_event_rule.source[each.key].name
  event_bus_name = aws_cloudwatch_event_rule.source[each.key].event_bus_name
  arn            = aws_sqs_queue.push.arn

  # Events EventBridge cannot deliver (queue policy, throttling) land in the
  # DLQ after the retries instead of being dropped.
  retry_policy {
    maximum_event_age_in_seconds = 3600
    maximum_retry_attempts       = 24
  }

  dead_letter_config {
    arn = aws_sqs_queue.push_dlq.arn
  }
}

resource "aws_sqs_queue" "push_dlq" {
  name                      = "${var.name_prefix}-connector-push-dlq"
  message_retention_seconds = 1209600 # 14 days: poison events stay inspectable.
  sqs_managed_sse_enabled   = true
}

resource "aws_sqs_queue" "push" {
  name = "${var.name_prefix}-connector-push"
  # A push event only nudges the matching connection's next poll.
  visibility_timeout_seconds = 60
  message_retention_seconds  = 345600 # 4 days
  sqs_managed_sse_enabled    = true

  redrive_policy = jsonencode({
    deadLetterTargetArn = aws_sqs_queue.push_dlq.arn
    maxReceiveCount     = 5
  })
}

# Only the push queue may redrive into the DLQ. A separate resource: the
# queue's redrive_policy already references the DLQ.
resource "aws_sqs_queue_redrive_allow_policy" "push_dlq" {
  queue_url = aws_sqs_queue.push_dlq.id
  redrive_allow_policy = jsonencode({
    redrivePermission = "byQueue"
    sourceQueueArns   = [aws_sqs_queue.push.arn]
  })
}

# The rules' targets dead-letter undeliverable events here.
resource "aws_sqs_queue_policy" "push_dlq" {
  queue_url = aws_sqs_queue.push_dlq.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.push_dlq.arn
        Condition = {
          ArnEquals = { "aws:SourceArn" = [for r in aws_cloudwatch_event_rule.source : r.arn] }
        }
      }
    ]
  })
}

# Only the module's rules may enqueue.
resource "aws_sqs_queue_policy" "push" {
  queue_url = aws_sqs_queue.push.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect    = "Allow"
        Principal = { Service = "events.amazonaws.com" }
        Action    = "sqs:SendMessage"
        Resource  = aws_sqs_queue.push.arn
        Condition = {
          ArnEquals = { "aws:SourceArn" = [for r in aws_cloudwatch_event_rule.source : r.arn] }
        }
      }
    ]
  })
}

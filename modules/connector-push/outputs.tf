output "queue_url" {
  description = "Connector push SQS queue URL the collector reads."
  value       = aws_sqs_queue.push.url
}

output "queue_arn" {
  description = "Connector push SQS queue ARN (for the collector task-role consume grant)."
  value       = aws_sqs_queue.push.arn
}

output "partner_event_bus_arns" {
  description = "Partner event buses this module created, keyed by source name."
  value       = { for k, b in aws_cloudwatch_event_bus.partner : k => b.arn }
}

output "rule_buses" {
  description = "Event bus of each source's rule (null = the default bus)."
  value       = { for k, r in aws_cloudwatch_event_rule.source : k => r.event_bus_name }
}

output "rule_patterns" {
  description = "Event pattern of each source's rule."
  value       = { for k, r in aws_cloudwatch_event_rule.source : k => r.event_pattern }
}

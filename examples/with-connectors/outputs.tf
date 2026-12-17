output "collector_endpoint" {
  description = "Base URL developers point tokeniq sync at."
  value       = module.tokeniq.collector_endpoint
}

output "connector_egress_hosts" {
  description = "API hosts the collector calls, for any egress proxy or firewall in front of the private subnets."
  value       = module.tokeniq.connector_egress_hosts
}

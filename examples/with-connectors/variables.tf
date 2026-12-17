variable "region" {
  description = "AWS region to deploy into."
  type        = string
}

variable "vpc_id" {
  description = "VPC the data plane deploys into (developers must reach it via VPN/DirectConnect/peering)."
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for the services and the internal NLB."
  type        = list(string)
}

variable "tenant_id" {
  description = "Tenant identifier stamped on all telemetry."
  type        = string
}

variable "image_registry" {
  description = "Container registry holding the TokenIQ images."
  type        = string
}

variable "acm_certificate_arn" {
  description = "ACM certificate covering dns_name, for the NLB TLS listener."
  type        = string
}

variable "dns_name" {
  description = "Fully qualified DNS name developers call the collector by (e.g. tokeniq.example.com). Must be covered by the ACM certificate."
  type        = string
}

variable "route53_zone_id" {
  description = "Route 53 hosted zone to create the collector alias record in. Empty skips DNS (point your own DNS at the nlb_dns_name output instead)."
  type        = string
  default     = ""
}

variable "trello_secret_arn" {
  description = "Full ARN of your Trello connection secret: a JSON object {\"key\": \"<Power-Up API key>\", \"token\": \"<read-only member token>\"}, created with aws secretsmanager create-secret."
  type        = string
}

variable "trello_boards" {
  description = "Trello board IDs to read. Empty reads every open board the token's member belongs to."
  type        = list(string)
  default     = []
}

variable "linear_secret_arn" {
  description = "Full ARN of your Linear connection secret: the read-only personal API key as a plain string (read as token) or {\"token\": \"...\"}."
  type        = string
}

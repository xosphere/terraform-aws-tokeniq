variable "name_prefix" {
  description = "Prefix for the connector push queue, rules and partner event buses."
  type        = string
}

variable "sources" {
  description = "Push sources keyed by name (validated by the root module's connector_push): one of partner_event_source or aws_source each, optional detail_types."
  type = map(object({
    connection               = optional(string)
    partner_event_source     = optional(string)
    create_partner_event_bus = optional(bool, true)
    aws_source               = optional(string)
    detail_types             = optional(list(string), [])
  }))
}

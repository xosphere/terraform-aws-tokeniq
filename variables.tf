variable "vpc_id" {
  description = "VPC the data plane deploys into. Cloud Map private DNS is VPC-wide, so every consumer must live in (or peer with) this VPC."
  type        = string
}

variable "name_prefix" {
  description = "Prefix for every named resource (topics, queues, buckets, secrets, DNS namespace records). Change it to run multiple instances of the module in one account."
  type        = string
  default     = "tokeniq"
}

variable "discovery_namespace" {
  description = "Cloud Map private DNS namespace for in-VPC service discovery (collector.<namespace>, data-service.<namespace>)."
  type        = string
  default     = "tokeniq.local"
}

variable "wal_bucket_name" {
  description = "Name for the WAL S3 bucket. Empty string derives \"<name_prefix>-wal-<account_id>\"."
  type        = string
  default     = ""
}

variable "private_subnet_ids" {
  description = "Private subnets the collector and enricher Fargate tasks run in."
  type        = list(string)
}

variable "data_service_subnet_id" {
  description = "Single private subnet for the data-service (single-node, AZ-pinned: its persistent EBS volume lives in this subnet's AZ). Empty string uses the first entry of private_subnet_ids."
  type        = string
  default     = ""
}

variable "cluster_arn" {
  description = "Existing ECS cluster ARN for the collector and enricher Fargate services. Empty string creates a cluster named after name_prefix. The data-service always runs on its own EC2 cluster either way."
  type        = string
  default     = ""
}

variable "tenant_id" {
  description = "Tenant identifier stamped on all telemetry (TOKENIQ_TENANT_ID)."
  type        = string
}

variable "image_registry" {
  description = "Container registry holding the TokenIQ images (e.g. an ECR registry URL). Image URIs are composed as <image_registry>/tokeniq-<service>:<image_tag>."
  type        = string
}

variable "image_tag" {
  description = "Tag for all three TokenIQ service images."
  type        = string
  default     = "latest"
}

# --- Sizing ---

variable "collector_cpu" {
  description = "Collector Fargate task CPU units."
  type        = number
  default     = 512
}

variable "collector_memory" {
  description = "Collector Fargate task memory (MiB)."
  type        = number
  default     = 1024
}

variable "enricher_cpu" {
  description = "Enricher Fargate task CPU units."
  type        = number
  default     = 512
}

variable "enricher_memory" {
  description = "Enricher Fargate task memory (MiB). GOMEMLIMIT is derived at ~90% of this."
  type        = number
  default     = 2048
}

variable "data_service_instance_type" {
  description = "data-service EC2 instance type. Must fit TWO concurrent data_service_container_memory_mib tasks during a same-host overlap deploy, plus 2 task ENIs. t3.large holds two 3072-MiB tasks; t3.medium cannot."
  type        = string
  default     = "t3.large"
}

variable "data_service_data_volume_gib" {
  description = "data-service persistent EBS data volume size (GiB) for the SQLite file."
  type        = number
  default     = 50
}

variable "data_service_container_memory_mib" {
  description = "Hard memory limit for the data-service container. Leave headroom for the ECS agent + OS on the chosen instance type."
  type        = number
  default     = 3072
}

variable "log_retention_days" {
  description = "CloudWatch log retention for all service log groups."
  type        = number
  default     = 30
}

variable "create_kiro_tenant_key" {
  description = "Generate the Kiro sweep tenant key inside the module (recommended). Set false to supply your own via kiro_tenant_key. Either way the plaintext never lands in Terraform state — it is written to Secrets Manager with a write-only argument."
  type        = bool
  default     = true
}

variable "kiro_tenant_key" {
  description = "Externally supplied Kiro sweep HMAC tenant key. Only read when create_kiro_tenant_key is false. Ephemeral: supply it at apply time; it is never persisted to state or plan."
  type        = string
  default     = null
  ephemeral   = true
}

variable "kiro_tenant_key_version" {
  description = "Bump to rotate the Kiro tenant key (rewrites the secret version). After rotating, every enrolled developer machine must re-run `tokeniq sync configure --force` with the new key."
  type        = number
  default     = 1
}

# --- Ingress ---

variable "create_load_balancer" {
  description = "Create an NLB in front of the collector. false = in-VPC service-discovery access only (clients must resolve Cloud Map private DNS)."
  type        = bool
  default     = true
}

variable "internet_facing" {
  description = "Make the collector NLB internet-facing. STRONGLY consider keeping this false and reaching the collector over a VPN/DirectConnect instead: the collector authenticates every request, but an internal NLB removes the exposed surface entirely. true requires allowed_ingress_cidrs and public_subnet_ids."
  type        = bool
  default     = false

  validation {
    condition     = !var.internet_facing || length(var.public_subnet_ids) > 0
    error_message = "internet_facing requires public_subnet_ids for the NLB."
  }
}

variable "public_subnet_ids" {
  description = "Public subnets for the NLB when internet_facing. Unused otherwise."
  type        = list(string)
  default     = []
}

variable "allowed_ingress_cidrs" {
  description = "CIDRs allowed to reach the collector NLB on 443. REQUIRED when internet_facing — scope to your developers' egress CIDRs, never 0.0.0.0/0. For an internal NLB, empty defaults to the VPC CIDR."
  type        = list(string)
  default     = []
}

variable "tls_mode" {
  description = "\"acm\" (default): NLB TLS listener terminates with an ACM certificate — clients trust system roots, zero client TLS config (requires acm_certificate_arn + dns_name). \"self_signed\": no domain needed — NLB passes TCP through to the collector's generated self-signed cert; distribute the collector_ca_pem output to developers."
  type        = string
  default     = "acm"
}

variable "acm_certificate_arn" {
  description = "ACM certificate for the NLB TLS listener (tls_mode = \"acm\"). Must cover dns_name."
  type        = string
  default     = ""
}

variable "route53_zone_id" {
  description = "Route 53 hosted zone to create the collector alias record in. Empty skips DNS."
  type        = string
  default     = ""
}

variable "dns_name" {
  description = "Fully qualified DNS name clients call the collector by (e.g. tokeniq.example.com)."
  type        = string
  default     = ""
}

# --- Pricing-at-ingest ---

variable "price_book_url" {
  description = "Hosted price-book object URL the collector fills cost_usd for gateway turns from. Empty disables pricing-at-ingest."
  type        = string
  default     = ""
}

# --- LiteLLM landing-zone intake (opt-in) ---

variable "litellm_intake_enabled" {
  description = "Create the LiteLLM collector intake (intake SQS queue, EventBridge rule, collector env + bucket read grant). Requires litellm_events_bucket. The customer's LiteLLM bucket itself is never created or modified — enable EventBridge notifications on it yourself."
  type        = bool
  default     = false

  validation {
    condition     = !var.litellm_intake_enabled || var.litellm_events_bucket != ""
    error_message = "litellm_intake_enabled requires litellm_events_bucket."
  }
}

variable "litellm_events_bucket" {
  description = "Name of your existing LiteLLM raw-events S3 bucket the collector reads announced objects from."
  type        = string
  default     = ""
}

variable "litellm_events_prefix" {
  description = "Optional S3 key prefix (LiteLLM s3_path) to scope intake to LiteLLM objects when the bucket is shared. Empty ingests every Object Created event on the bucket."
  type        = string
  default     = ""
}

# --- CodeCommit live intake (opt-in) ---

variable "git_codecommit_intake_enabled" {
  description = "Enable the live CodeCommit push intake: an EventBridge rule (scoped to codecommit_repos) → SQS queue the collector consumes, recording a git push per branch push straight from the event. Requires a non-empty codecommit_repos."
  type        = bool
  default     = false

  validation {
    condition     = !var.git_codecommit_intake_enabled || length(var.codecommit_repos) > 0
    error_message = "git_codecommit_intake_enabled requires at least one repository in codecommit_repos."
  }
}

# --- Git REST backfill (opt-in per provider) ---
# Credentials are customer-supplied by secret ARN: the module never owns a PAT
# or App key. Keep a provider OFF until its secret carries a value — ECS cannot
# resolve a secret with no AWSCURRENT version, so injecting an empty one
# crashloops the task.

variable "git_github_backfill_enabled" {
  description = "Enable the GitHub App backfill. Requires git_github_app_id and git_github_app_private_key_secret_arn."
  type        = bool
  default     = false

  validation {
    condition     = !var.git_github_backfill_enabled || (var.git_github_app_id != "" && var.git_github_app_private_key_secret_arn != "")
    error_message = "git_github_backfill_enabled requires git_github_app_id and git_github_app_private_key_secret_arn."
  }
}

variable "git_github_app_id" {
  description = "GitHub App ID for the backfill (non-sensitive identifier)."
  type        = string
  default     = ""
}

variable "git_github_app_private_key_secret_arn" {
  description = "Secrets Manager ARN of the GitHub App private key PEM, created and populated by the customer."
  type        = string
  default     = ""
}

variable "git_poll_interval" {
  description = "Base sweep cadence for the collector's outbound GitHub Events poller. The collector enforces a 60s floor and honors per-repo X-Poll-Interval."
  type        = string
  default     = "60s"
}

variable "git_gitlab_backfill_enabled" {
  description = "Enable the GitLab backfill. Requires git_gitlab_backfill_token_secret_arn."
  type        = bool
  default     = false

  validation {
    condition     = !var.git_gitlab_backfill_enabled || var.git_gitlab_backfill_token_secret_arn != ""
    error_message = "git_gitlab_backfill_enabled requires git_gitlab_backfill_token_secret_arn."
  }
}

variable "git_gitlab_backfill_token_secret_arn" {
  description = "Secrets Manager ARN of the GitLab backfill token, created and populated by the customer."
  type        = string
  default     = ""
}

variable "git_codecommit_backfill_enabled" {
  description = "Enable the AWS CodeCommit backfill. Auth is the in-account enricher task role (no secret)."
  type        = bool
  default     = false
}

variable "codecommit_repos" {
  description = "CodeCommit repository names the enricher backfill may read. Scopes the task-role grant; empty grants nothing."
  type        = list(string)
  default     = []
}

variable "codecommit_account_id" {
  description = "AWS account that owns the CodeCommit repos, when different from this account. Empty = same-account topology."
  type        = string
  default     = ""
}

variable "codecommit_read_role_arn" {
  description = "Role ARN (in codecommit_account_id) the enricher assumes to read CodeCommit cross-account. Empty = in-account task-role read."
  type        = string
  default     = ""
}

# --- Connectors (TIQ-680) ---
# Third-party connections the collector's connector runner polls
# (tokeniq-platform pkg/connector). Credentials are customer-owned (ruling D1):
# each connection names its own Secrets Manager secret by ARN, and the module
# never reads or stores a value. See README "Connectors".

variable "connectors" {
  description = <<-EOT
    Connections the collector's connector runner polls, keyed by connection name
    (^[a-z][a-z0-9_]{0,31}$; the connector key unless `connector` is set). Each value is
    an object with these attributes, all optional:
      connector             = connector key when the name differs (two Jira sites: jira_eu, jira_us)
      enabled               = bool, default true
      secret_arn            = full Secrets Manager ARN (with its 6-character suffix) of the
                              connection's secret; any region
      kms_key_arn           = the secret's customer-managed KMS key ARN (omit for aws/secretsmanager)
      base_url              = https API root override (self-hosted or per-site instances)
      settings              = the connector's settings: each value a string, a list of strings
                              or a map of strings (Trello: boards = [...], list_states = {...})
      interval              = poll interval of at least 1m in whole h/m/s, e.g. "15m", "1h30m"
                              (runner default when unset)
      rotate_refresh_token  = bool, default false: grants secretsmanager:PutSecretValue and
                              UpdateSecretVersionStage on the secret, for own_oauth_app
                              connections whose refresh tokens rotate
      role_arn, external_id = iam_role identity (instead of secret_arn)
      audience, service_account_email = wif identity (instead of secret_arn)
    An enabled connection needs secret_arn or an identity. Identity-only connections are
    validated but left out of the runner's config until it supports identities (TIQ-710).
    The type is `any` because settings mix strings, lists and maps; every attribute is
    checked below and unknown attributes are rejected.
  EOT
  type        = any
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for name, c in var.connectors : can(keys(c))])
    error_message = "connectors: each connection must be an object."
  }

  validation {
    condition     = alltrue([for name, c in var.connectors : can(regex("^[a-z][a-z0-9_]{0,31}$", name))])
    error_message = "connectors: connection names must match ^[a-z][a-z0-9_]{0,31}$ (lower-case letters, digits, underscores)."
  }

  validation {
    condition = alltrue([for name, c in var.connectors : try(length(setsubtract(keys(c), [
      "connector", "enabled", "secret_arn", "kms_key_arn", "base_url", "settings", "interval",
      "rotate_refresh_token", "role_arn", "external_id", "audience", "service_account_email",
    ])) == 0, false)])
    error_message = "connectors: unknown attribute. Allowed: connector, enabled, secret_arn, kms_key_arn, base_url, settings, interval, rotate_refresh_token, role_arn, external_id, audience, service_account_email."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      try(c.connector, null) == null || can(regex("^[a-z][a-z0-9_]{0,31}$", c.connector))
    ])
    error_message = "connectors: connector must be a connector key matching ^[a-z][a-z0-9_]{0,31}$."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      can(tobool(try(coalesce(c.enabled, true), true))) && can(tobool(try(coalesce(c.rotate_refresh_token, false), false)))
    ])
    error_message = "connectors: enabled and rotate_refresh_token must be booleans."
  }

  # Whether a connection has a secret or key is decided by the attribute being
  # set, so its value can be unknown at plan (a secret created in the same
  # root); an explicit null would read as set.
  validation {
    condition = alltrue([for name, c in var.connectors :
      (!contains(keys(c), "secret_arn") || try(c.secret_arn != null, true)) &&
      (!contains(keys(c), "kms_key_arn") || try(c.kms_key_arn != null, true))
    ])
    error_message = "connectors: omit secret_arn or kms_key_arn rather than setting it to null."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      try(c.secret_arn, null) == null || can(regex("^arn:aws(-[a-z]+)*:secretsmanager:[a-z]{2}(-[a-z]+)+-[0-9]:[0-9]{12}:secret:[A-Za-z0-9/_+=.@-]+-[A-Za-z0-9]{6}$", c.secret_arn))
    ])
    error_message = "connectors: secret_arn must be a full Secrets Manager secret ARN, including the 6-character suffix AWS appends to the name (aws secretsmanager describe-secret --secret-id <name> --query ARN)."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      !try(tobool(coalesce(c.enabled, true)), true) ||
      contains(keys(c), "secret_arn") ||
      try(c.role_arn, null) != null ||
      (try(c.audience, null) != null && try(c.service_account_email, null) != null)
    ])
    error_message = "connectors: an enabled connection needs secret_arn, role_arn, or audience with service_account_email."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      !try(tobool(coalesce(c.rotate_refresh_token, false)), false) || contains(keys(c), "secret_arn")
    ])
    error_message = "connectors: rotate_refresh_token requires secret_arn (the runner writes the rotated refresh token back to that secret)."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      try(c.kms_key_arn, null) == null || try(
        can(regex("^arn:aws(-[a-z]+)*:kms:[a-z0-9-]+:[0-9]{12}:key/[A-Za-z0-9-]+$", c.kms_key_arn)) &&
        split(":", c.kms_key_arn)[3] == split(":", c.secret_arn)[3],
        false
      )
    ])
    error_message = "connectors: kms_key_arn must be a KMS key ARN (arn:...:kms:<region>:<account>:key/<id>, not an alias) in the same region as secret_arn, which it requires."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      (try(c.secret_arn, null) == null || split(":", c.secret_arn)[1] == data.aws_partition.current.partition) &&
      (try(c.kms_key_arn, null) == null || split(":", c.kms_key_arn)[1] == data.aws_partition.current.partition)
    ])
    error_message = "connectors: secret_arn and kms_key_arn must be in this deployment's partition (arn:aws, arn:aws-us-gov or arn:aws-cn)."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      try(c.base_url, null) == null || can(regex("^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^\\s]*)?$", c.base_url))
    ])
    error_message = "connectors: base_url must be an https URL."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      try(c.interval, null) == null || try(
        can(regex("^([0-9]+h)?([0-9]+m)?([0-9]+s)?$", c.interval)) && c.interval != "" &&
        (tonumber(try(regex("^([0-9]+)h", c.interval)[0], "0")) * 3600 +
          tonumber(try(regex("([0-9]+)m", c.interval)[0], "0")) * 60 +
        tonumber(try(regex("([0-9]+)s$", c.interval)[0], "0"))) >= 60,
        false
      )
    ])
    error_message = "connectors: interval must be a duration of at least 1m in whole hours, minutes and seconds, such as \"90s\", \"15m\", \"1h\" or \"1h30m\"."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      try(c.settings, null) == null || can(keys(c.settings)) && try(alltrue([for k, v in c.settings :
        v != null && (
          can(tostring(v)) ||
          try(alltrue([for e in tolist(v) : e != null && can(tostring(e))]), false) ||
          try(alltrue([for e in values(tomap(v)) : e != null && can(tostring(e))]), false)
        )
      ]), false)
    ])
    error_message = "connectors: settings must be an object whose values are strings, lists of strings or maps of strings."
  }

  validation {
    condition = alltrue([for name, c in var.connectors :
      (try(c.role_arn, null) == null || can(regex("^arn:aws(-[a-z]+)*:iam::[0-9]{12}:role/.+$", c.role_arn))) &&
      (try(c.external_id, null) == null || try(c.role_arn, null) != null) &&
      ((try(c.audience, null) == null) == (try(c.service_account_email, null) == null)) &&
      (try(c.service_account_email, null) == null || can(regex("^[^@\\s]+@[^@\\s]+$", c.service_account_email)))
    ])
    error_message = "connectors: role_arn must be an IAM role ARN and external_id needs role_arn; audience and service_account_email (an email) go together."
  }
}

# The GitHub connector (TIQ-683) reuses the git collector's GitHub App: the
# same key secret (git_github_app_private_key_secret_arn) and App ID
# (git_github_app_id). Enabling this adds a `github` connection to the
# connectors above, so the task role gets the same per-secret grants.
variable "github_connector" {
  description = <<-EOT
    Optional `github` connection built from the git collector's GitHub App
    (git_github_app_id and git_github_app_private_key_secret_arn), so the connector
    runner reuses the App's key secret. Off by default. Attributes, all optional:
      enabled                 = bool, default false
      org                     = the organization login (github.com/<org>); required when enabled
      kms_key_arn             = the key secret's customer-managed KMS key ARN (omit for aws/secretsmanager)
      base_url                = GitHub Enterprise Server API root, https://<host>/api/v3
      interval                = poll interval of at least 1m, e.g. "15m" (runner default when unset)
      repos                   = full names (owner/name) to read; unset reads every repository of the installation
      environments            = deployment environments to read; unset reads all
      production_environments = environments that count in DORA (runner default: production, prod)
      change_failure          = statuses that count as a failed change (runner default: failure, error)
      backfill_from           = first-poll start, YYYY-MM-DDTHH:MM:SSZ (runner default: 13 months back)
    Mutually exclusive with a `github` key in connectors.
  EOT
  type = object({
    enabled                 = optional(bool, false)
    org                     = optional(string)
    kms_key_arn             = optional(string)
    base_url                = optional(string)
    interval                = optional(string)
    repos                   = optional(list(string))
    environments            = optional(list(string))
    production_environments = optional(list(string))
    change_failure          = optional(list(string))
    backfill_from           = optional(string)
  })
  default  = {}
  nullable = false

  validation {
    condition     = !var.github_connector.enabled || try(var.github_connector.org != "" && var.github_connector.org != null, false)
    error_message = "github_connector: org (the GitHub organization login) is required when enabled."
  }

  validation {
    condition     = !var.github_connector.enabled || can(regex("^[0-9]+$", var.git_github_app_id))
    error_message = "github_connector: requires git_github_app_id, the GitHub App's numeric ID."
  }

  validation {
    condition = !var.github_connector.enabled || try(
      can(regex("^arn:aws(-[a-z]+)*:secretsmanager:[a-z]{2}(-[a-z]+)+-[0-9]:[0-9]{12}:secret:[A-Za-z0-9/_+=.@-]+-[A-Za-z0-9]{6}$", var.git_github_app_private_key_secret_arn)) &&
      split(":", var.git_github_app_private_key_secret_arn)[1] == data.aws_partition.current.partition,
      false
    )
    error_message = "github_connector: requires git_github_app_private_key_secret_arn as a full Secrets Manager ARN in this partition, including the 6-character suffix (aws secretsmanager describe-secret --secret-id <name> --query ARN): the connector runner reads it with the task role, which is granted that exact ARN."
  }

  validation {
    condition     = !var.github_connector.enabled || !contains(keys(var.connectors), "github")
    error_message = "github_connector: connectors already has a github connection; use one or the other."
  }

  validation {
    condition = var.github_connector.kms_key_arn == null || try(
      can(regex("^arn:aws(-[a-z]+)*:kms:[a-z0-9-]+:[0-9]{12}:key/[A-Za-z0-9-]+$", var.github_connector.kms_key_arn)) &&
      split(":", var.github_connector.kms_key_arn)[1] == data.aws_partition.current.partition &&
      split(":", var.github_connector.kms_key_arn)[3] == split(":", var.git_github_app_private_key_secret_arn)[3],
      false
    )
    error_message = "github_connector: kms_key_arn must be a KMS key ARN (arn:...:kms:<region>:<account>:key/<id>, not an alias) in this partition and in the same region as git_github_app_private_key_secret_arn."
  }

  validation {
    condition     = var.github_connector.base_url == null || can(regex("^https://[A-Za-z0-9.-]+(:[0-9]+)?(/[^\\s]*)?$", var.github_connector.base_url))
    error_message = "github_connector: base_url must be an https URL (GitHub Enterprise Server: https://<host>/api/v3)."
  }

  validation {
    condition = var.github_connector.interval == null || try(
      can(regex("^([0-9]+h)?([0-9]+m)?([0-9]+s)?$", var.github_connector.interval)) && var.github_connector.interval != "" &&
      (tonumber(try(regex("^([0-9]+)h", var.github_connector.interval)[0], "0")) * 3600 +
        tonumber(try(regex("([0-9]+)m", var.github_connector.interval)[0], "0")) * 60 +
      tonumber(try(regex("([0-9]+)s$", var.github_connector.interval)[0], "0"))) >= 60,
      false
    )
    error_message = "github_connector: interval must be a duration of at least 1m in whole hours, minutes and seconds, such as \"15m\" or \"1h\"."
  }

  validation {
    condition = alltrue([for l in [
      var.github_connector.repos, var.github_connector.environments,
      var.github_connector.production_environments, var.github_connector.change_failure,
    ] : l == null || alltrue([for e in coalesce(l, []) : e != null])])
    error_message = "github_connector: repos, environments, production_environments and change_failure must not contain null."
  }
}

variable "connector_push" {
  description = <<-EOT
    Optional EventBridge push for connectors (ruling F2), keyed by source name
    (^[a-z][a-z0-9_]{0,31}$). Each source is an EventBridge rule routing to one connector push
    SQS queue the collector may read. Set exactly one of:
      partner_event_source = an EventBridge partner event source name (aws.partner/...); the module
                             creates its partner event bus unless create_partner_event_bus = false
                             (the bus already exists, named after the source)
      aws_source           = an AWS service source on the default bus (aws.codepipeline, aws.cloudwatch, ...)
    detail_types optionally narrows the rule. connection names the connection the events reconcile.
    Empty (the default) creates nothing. The runner's consumer is not built yet (TIQ-694): the queue
    fills (4-day retention) but is not read until then. Partner payloads can carry content; the
    consumer drops it and it never leaves the account.
  EOT
  type = map(object({
    connection               = optional(string)
    partner_event_source     = optional(string)
    create_partner_event_bus = optional(bool, true)
    aws_source               = optional(string)
    detail_types             = optional(list(string), [])
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for k, s in var.connector_push : can(regex("^[a-z][a-z0-9_]{0,31}$", k))])
    error_message = "connector_push: source names must match ^[a-z][a-z0-9_]{0,31}$."
  }

  validation {
    condition = alltrue([for k, s in var.connector_push :
      (s.partner_event_source == null) != (s.aws_source == null)
    ])
    error_message = "connector_push: set exactly one of partner_event_source or aws_source per source."
  }

  validation {
    condition = alltrue([for k, s in var.connector_push :
      s.partner_event_source == null || can(regex("^aws\\.partner/[A-Za-z0-9._/-]+$", s.partner_event_source))
    ])
    error_message = "connector_push: partner_event_source must be a partner event source name (aws.partner/<partner>/...)."
  }

  validation {
    condition = alltrue([for k, s in var.connector_push :
      s.aws_source == null || can(regex("^aws\\.[a-z0-9.-]+$", s.aws_source)) && !startswith(coalesce(s.aws_source, "x"), "aws.partner")
    ])
    error_message = "connector_push: aws_source must be an AWS service event source such as aws.codepipeline (partner sources go in partner_event_source)."
  }

  validation {
    condition     = alltrue([for k, s in var.connector_push : length("${var.name_prefix}-connector-push-${k}") <= 64])
    error_message = "connector_push: EventBridge rule names (<name_prefix>-connector-push-<source>) must fit in 64 characters; shorten name_prefix or the source name."
  }
}

# --- Session analyzer ---

variable "session_analyzer_enabled" {
  description = "Enable the session analyzer. Requires session_analyzer_llm_endpoint and session_analyzer_llm_api_key_secret_arn."
  type        = bool
  default     = false

  validation {
    condition     = !var.session_analyzer_enabled || (var.session_analyzer_llm_endpoint != "" && var.session_analyzer_llm_api_key_secret_arn != "")
    error_message = "session_analyzer_enabled requires session_analyzer_llm_endpoint and session_analyzer_llm_api_key_secret_arn."
  }
}

variable "session_analyzer_llm_endpoint" {
  description = "OpenAI-compatible in-account LLM endpoint the session analyzer calls. The binary rejects direct SaaS provider hosts — point this at an in-account proxy."
  type        = string
  default     = ""
}

variable "session_analyzer_llm_model" {
  description = "Model name the session analyzer requests, as exposed by the in-account proxy's model list."
  type        = string
  default     = "claude-haiku-4-5"
}

variable "session_analyzer_llm_api_key_secret_arn" {
  description = "Secrets Manager ARN of the analyzer's LLM API key, created and populated by the customer."
  type        = string
  default     = ""
}

# --- Metadata export to the hosted plane ---
# Export turns on only when BOTH the ingest endpoint and the vendor-delegated
# tenant-key secret ARN are set. Only content-free metadata ever egresses —
# LLM turn content NEVER leaves this account.

variable "export_endpoint" {
  description = "HTTPS ingest endpoint of the hosted plane the collector and enricher export content-free metadata to. Empty disables export."
  type        = string
  default     = ""
}

variable "export_tenant_key_secret_arn" {
  description = "ARN of this tenant's vendor-hosted HMAC key secret the exporters sign with. Empty disables export."
  type        = string
  default     = ""
}

variable "export_privatelink_service_name" {
  description = "Vendor-published PrivateLink endpoint-service name (vpce-svc-...) for the hosted-plane ingest, shared during onboarding. Set to create the interface endpoint that makes export_endpoint resolve privately in-VPC. Empty skips PrivateLink (export then needs another route to the endpoint, e.g. NAT egress)."
  type        = string
  default     = ""
}

variable "export_privatelink_service_region" {
  description = "Region of the hosted plane's ingest endpoint service. Empty derives it from export_privatelink_service_name. A region other than this deployment's makes the interface endpoint connect cross-region (AWS PrivateLink cross-region connectivity), so the customer plane can run in a region the hosted plane supports, such as us-east-1 for a us-west-2 service."
  type        = string
  default     = ""
}

variable "export_privatelink_ingest_port" {
  description = "Port the hosted-plane ingest listens on behind the PrivateLink endpoint. Must match the port in export_endpoint."
  type        = number
  default     = 8080
}

variable "export_identity_user_mode" {
  description = "Per-tenant user identity export mode: \"plaintext\" exports the friendly user email in user_id, \"pseudonymous\" HMAC-pseudonymizes the raw ID with the non-egressing key."
  type        = string
  default     = "plaintext"

  validation {
    condition     = contains(["plaintext", "pseudonymous"], var.export_identity_user_mode)
    error_message = "export_identity_user_mode must be \"plaintext\" or \"pseudonymous\"."
  }
}

variable "export_identity_team_mode" {
  description = "Per-tenant team identity export mode: \"plaintext\" exports the friendly team name in team_id, \"pseudonymous\" HMAC-pseudonymizes the raw ID with the non-egressing key."
  type        = string
  default     = "plaintext"

  validation {
    condition     = contains(["plaintext", "pseudonymous"], var.export_identity_team_mode)
    error_message = "export_identity_team_mode must be \"plaintext\" or \"pseudonymous\"."
  }
}

# --- Gateway (optional inference data plane) ---

variable "gateway_enabled" {
  description = "Deploy the TokenIQ Gateway next to the data plane. The gateway proxies LLM traffic (OpenAI-compatible + native Anthropic surfaces), enforces signed-bundle config (virtual keys, routing, budgets, policies), and pushes turn telemetry to the collector. Requires ingress tls_mode \"acm\": the telemetry client verifies the collector's certificate against system roots."
  type        = bool
  default     = false
}

variable "gateway_image_tag" {
  description = "Tag for the gateway image (composed as <image_registry>/tokeniq-gateway:<tag>). Pin a released version; override gateway_image to pull from a different registry."
  type        = string
  default     = "latest"
}

variable "gateway_image" {
  description = "Full gateway image reference, overriding the image_registry composition (e.g. \"xosphere/tokeniq-gateway:vX.Y.Z\" straight from Docker Hub)."
  type        = string
  default     = ""
}

variable "gateway_alb_subnet_ids" {
  description = "Subnets for the gateway ALB. Defaults to private_subnet_ids (internal ALB); set public subnets together with gateway_internal = false for an internet-facing gateway."
  type        = list(string)
  default     = []
}

variable "gateway_internal" {
  description = "Whether the gateway ALB is internal. Internet-facing is an explicit opt-in."
  type        = bool
  default     = true
}

variable "gateway_allowed_ingress_cidrs" {
  description = "CIDRs allowed to reach the gateway ALB (developer/VPN ranges; include the VPC CIDR when the session analyzer targets the gateway)."
  type        = list(string)
  default     = []
}

variable "gateway_certificate_arn" {
  description = "ACM certificate for the gateway ALB HTTPS listener. Required when gateway_enabled."
  type        = string
  default     = ""
}

variable "gateway_dns_name" {
  description = "Hostname for the gateway alias record (with route53_zone_id). Optional."
  type        = string
  default     = ""
}

variable "gateway_bundle_public_key" {
  description = "Hex Ed25519 public key the gateway pins for bundle verification (from `tokeniq gateway init` or the hosted console). Required when gateway_enabled."
  type        = string
  default     = ""
}

variable "gateway_bundle_url" {
  description = "Bundle-source base URL. Empty creates a module-owned public-read S3 bucket (Tier 2 self-managed); set the hosted config distributor (https://tokeniq-bundles.xosphere.io) for Tier 3, together with gateway_bundle_tenant_key_secret_arn."
  type        = string
  default     = ""
}

variable "gateway_bundle_seed_path" {
  description = "Local path to the signed bundle from `tokeniq gateway init`, published to the Tier 2 bucket on first apply (later publishes happen out-of-band and are never clobbered)."
  type        = string
  default     = ""
}

variable "gateway_bundle_tenant_key_secret_arn" {
  description = "Secrets Manager ARN of the tenant resolver key for the Tier 3 distributor bundle poll."
  type        = string
  default     = ""
}

variable "gateway_bedrock_enabled" {
  description = "Register the gateway's Bedrock serving adapter (the task role carries the invoke grant)."
  type        = bool
  default     = false
}

variable "gateway_bedrock_served_models" {
  description = "Bedrock models the gateway may invoke: bare foundation-model IDs or full ARNs."
  type        = list(string)
  default     = []
}

variable "gateway_cpu" {
  description = "Fargate CPU units for the gateway task."
  type        = number
  default     = 512
}

variable "gateway_memory" {
  description = "Fargate memory (MiB) for the gateway task."
  type        = number
  default     = 1024
}

variable "gateway_desired_count" {
  description = "Number of gateway tasks (stateless; scale freely)."
  type        = number
  default     = 1
}

variable "gateway_redis_mode" {
  description = "Shared Redis for the gateway: \"none\" (default; no Redis, so rate limits are per task, budgets are off and there is no response cache) or \"bundled\" (the module creates a two-node ElastiCache replication group in private_subnet_ids, plaintext with no AUTH, reachable only from the gateway tasks, and wires TOKENIQ_REDIS_ADDR). Bring-your-own Redis with TLS/AUTH is planned. Ignored when gateway_enabled is false."
  type        = string
  default     = "none"

  validation {
    condition     = contains(["none", "bundled"], var.gateway_redis_mode)
    error_message = "gateway_redis_mode must be \"none\" or \"bundled\"."
  }
}

variable "gateway_redis_node_type" {
  description = "ElastiCache node type for the bundled gateway Redis (two nodes: primary + replica)."
  type        = string
  default     = "cache.t4g.small"
}

variable "gateway_redis_engine" {
  description = "Engine for the bundled gateway Redis: \"valkey\" (default; Redis-compatible, cheaper per node-hour) or \"redis\"."
  type        = string
  default     = "valkey"

  validation {
    condition     = contains(["valkey", "redis"], var.gateway_redis_engine)
    error_message = "gateway_redis_engine must be \"valkey\" or \"redis\"."
  }
}

variable "gateway_redis_engine_version" {
  description = "Engine version for the bundled gateway Redis. Empty picks the default for the engine: 8.0 for valkey, 7.1 for redis."
  type        = string
  default     = ""
}

variable "gateway_extra_environment" {
  description = "Additional TOKENIQ_* environment for the gateway (never credentials)."
  type        = map(string)
  default     = {}
}

variable "gateway_extra_secrets" {
  description = "Additional gateway container secrets as env-name => Secrets Manager ARN (provider API keys such as TOKENIQ_ANTHROPIC_API_KEY). Provider keys live only in the customer account — never in bundles or the hosted plane."
  type        = map(string)
  default     = {}
}

# terraform-aws-tokeniq

Terraform module for the TokenIQ **customer data plane**: the in-account
collector, enrichers, data service, messaging fabric, and network ingress
that keep LLM turn content inside the customer's AWS environment. Only
content-free metadata ever leaves it — and only when export is explicitly
enabled.

> Status: under construction. The module surface (inputs/outputs) is not
> yet stable; do not pin to `main`.

## What it deploys

- **Collector** (ECS Fargate) — authenticated HTTPS ingest for `tokeniq sync`
  (Kiro/Claude Code sweeps), gateway turns, git webhooks, and the optional
  intakes below. Writes every payload to the WAL bucket and fans out over SNS.
- **Enricher** (ECS Fargate) — attribution, pattern engine, session indexing,
  optional git backfills and session analyzer.
- **Data service** (ECS on EC2, single node) — owns the SQLite store on a
  persistent, AZ-pinned EBS volume; serves REST sync reads and applies
  SQS batch upserts.
- **Messaging + storage** — SNS topics, per-enricher SQS queues with DLQs,
  private WAL S3 bucket, Cloud Map private DNS namespace, Secrets Manager
  secrets (tenant keys, TLS material, service auth tokens).
- **Ingress** — optional NLB in front of the collector with two TLS modes and
  an explicit internet-facing opt-in (see below).

## Layout

Root module composes internal submodules (the `terraform-aws-eks` pattern —
customers instantiate only the root):

| Path | Purpose |
|---|---|
| `modules/core` | Messaging (SNS/SQS), WAL bucket, secrets, service discovery |
| `modules/services` | Collector + enricher (Fargate), data service (EC2 + EBS) |
| `modules/ingress` | NLB, TLS modes (ACM / self-signed), DNS, internet-facing opt-in |
| `modules/intake-litellm` | Optional LiteLLM log intake (EventBridge → SQS) |
| `modules/intake-codecommit` | Optional CodeCommit live push intake |
| `modules/export` | Optional PrivateLink endpoint to the hosted plane |
| `modules/connector-push` | Optional connector push (EventBridge partner / AWS-native → SQS) |
| `modules/gateway` | Optional TokenIQ Gateway (ALB + ECS, signed-bundle config, telemetry push) |
| `examples/` | Complete, deployable example configurations |

## Quick start

Works with Terraform (>= 1.11) and OpenTofu (1.12, 1.13; CI validates both). Write the
source with its registry host, as below: the module is published on the Terraform
Registry, not on registry.opentofu.org, so OpenTofu can't resolve the short form
`xosphere/tokeniq/aws` ("Module not found"). With the host, both tools fetch it.

```hcl
module "tokeniq" {
  source  = "registry.terraform.io/xosphere/tokeniq/aws"
  version = "0.1.3"

  vpc_id             = "vpc-..."
  private_subnet_ids = ["subnet-...", "subnet-..."]

  tenant_id      = "acme"
  image_registry = "123456789012.dkr.ecr.us-west-2.amazonaws.com"

  # Internal NLB + ACM TLS (recommended): developers connect over your VPN
  # with zero TLS configuration.
  acm_certificate_arn = "arn:aws:acm:us-west-2:...:certificate/..."
  dns_name            = "tokeniq.example.com"
  route53_zone_id     = "Z..."
}
```

Requirements: Terraform >= 1.11, AWS provider >= 5.83.

## Choosing an ingress mode

Two independent choices — reachability and TLS:

| | `tls_mode = "acm"` (default) | `tls_mode = "self_signed"` |
|---|---|---|
| **Internal NLB** (default) | Recommended. Needs a VPN/DirectConnect route, an ACM cert, and a DNS name. Developers need zero TLS config. | Needs a VPN route, no domain. Developers trust `collector_ca_pem` via `--collector-ca`. |
| **`internet_facing = true`** | No VPN needed. Requires `public_subnet_ids` + tightly scoped `allowed_ingress_cidrs`. | No VPN, no domain. Same CIDR requirements, plus `--collector-ca`. |

- **`"acm"`** terminates client TLS at the NLB with your ACM certificate and
  re-encrypts to the task. Requires `acm_certificate_arn` + `dns_name`.
- **`"self_signed"`** passes TCP through the NLB; clients handshake directly
  with the collector's module-generated certificate. Distribute the
  `collector_ca_pem` output to developers.
- **Internet-facing is an explicit opt-in.** The collector authenticates every
  request, but keeping the NLB internal removes the exposed surface entirely —
  prefer a VPN. When you do go internet-facing, `allowed_ingress_cidrs` is
  required and must never be `0.0.0.0/0`.
- `create_load_balancer = false` skips the NLB: in-VPC clients call the
  collector via Cloud Map DNS (`collector.tokeniq.local`).

## Gateway (optional)

Set `gateway_enabled = true` to deploy the TokenIQ Gateway next to the
data plane: an ALB + Fargate service proxying LLM traffic (OpenAI-compatible
and native Anthropic surfaces, including the Claude Code gateway protocol)
with signed-bundle configuration — virtual keys, routing, budgets,
policies. Requirements and wiring:

- **Ingress must run `tls_mode = "acm"`.** The gateway pushes each turn's
  telemetry to the collector endpoint over authenticated HTTP and its
  client trusts system roots only; a `check` block flags self-signed
  configurations. The shared HMAC key is provisioned by `modules/core`
  and injected into both services automatically.
- **Trust anchor + first bundle.** Run `tokeniq gateway init` locally, set
  `gateway_bundle_public_key` to the printed public key, and point
  `gateway_bundle_seed_path` at the signed artifact — the module creates a
  versioned public-read bundle bucket (Tier 2), seeds it on first apply,
  and never overwrites later out-of-band publishes. For the hosted
  control plane (Tier 3), set `gateway_bundle_url` to the distributor,
  `https://tokeniq-bundles.xosphere.io`, plus
  `gateway_bundle_tenant_key_secret_arn`, and set
  `gateway_bundle_public_key` to your tenant's key from
  `tokeniq gateway config signing-key --quiet` (it exists once the tenant
  authors configuration in the console); migration between tiers is just
  those variables.
- **Provider API keys stay in your account.** Create Secrets Manager
  secrets and map them via `gateway_extra_secrets`
  (`{ TOKENIQ_ANTHROPIC_API_KEY = "arn:..." }`). They never ride in
  bundles or reach the hosted plane. Bedrock needs no key at all:
  `gateway_bedrock_served_models` grants the task role invoke access.
- Point developers' `ANTHROPIC_BASE_URL` (or OpenAI-compatible clients)
  at the `gateway_endpoint` output; the admin console token lives in the
  `gateway_admin_token_secret_arn` secret.

See `examples/with-gateway` for a complete configuration and the
`tokeniq` CLI's `docs/deploy-aws.md` for the worked walkthrough.

### Gateway Redis

The gateway tasks share state through Redis. With it:

- **rate limits are distributed**: enforced across every gateway task, not
  per task (without Redis, N tasks allow N times the configured rate);
- **budgets are enforced** (they are off without Redis);
- **the response cache** is on and shared by all tasks;
- **cost-estimator averages** are shared rather than per task;
- **SSO `/login`** works with more than one gateway task, because the login
  state survives the callback landing on a different task.

`gateway_redis_mode` picks how the gateway gets it:

| Mode | What you get |
|---|---|
| `"none"` (default) | No Redis. The gateway serves, with per-task rate limits, budgets off and no response cache. Existing installs are unchanged. |
| `"bundled"` (recommended) | The module creates an ElastiCache replication group (Valkey by default) and sets the gateway's `TOKENIQ_REDIS_ADDR` to its primary endpoint. |

The bundled Redis is a primary and a replica in different AZs with
automatic failover (`gateway_redis_node_type`, default `cache.t4g.small`;
`gateway_redis_engine` `"valkey"` or `"redis"`;
`gateway_redis_engine_version`, default 8.0 for Valkey and 7.1 for Redis),
encrypted at rest, with daily snapshots kept for one day. At the default
size it costs about $37/month on-demand in us-east-1/us-west-2 for Valkey
(about $47/month with `gateway_redis_engine = "redis"`). Changes such as a
node-type change wait for the Sunday 05:00–06:00 UTC maintenance window.
The `gateway_redis_endpoint` output shows the address.

**Security model.** The gateway cannot yet speak TLS or AUTH to Redis, so
the bundled Redis is **plaintext with no AUTH token**. Isolation is the
network: it lives only in `private_subnet_ids`, and its security group
admits TCP 6379 from the gateway tasks' security group and nothing else. Do
not open that security group to anything else. Bringing your own Redis (for
example an existing ElastiCache cluster with in-transit encryption and AUTH)
is planned, together with TLS/AUTH support in the gateway.

## Hosted plane (Xosphere-managed)

To deploy against Xosphere's hosted TokenIQ plane (metadata export over
PrivateLink, gateway config from signed bundles), start from
`examples/hosted-plane`. Your tenant key stays in Xosphere's account:
connect your AWS account in the TokenIQ console (Configure TokenIQ →
Connect your AWS account) and it shows the tenant key's secret ARN. Pass
that full ARN, unchanged, as both `export_tenant_key_secret_arn` and
`gateway_bundle_tenant_key_secret_arn`; the module reads it cross-account
and grants its execution roles `kms:Decrypt` via Secrets Manager for
Xosphere's key. No copy of the key is made in your account.

## Enrolling developers

1. Apply the module, then collect the enrollment materials:

   ```sh
   terraform output developer_onboarding_command
   aws secretsmanager get-secret-value --secret-id "$(terraform output -raw kiro_tenant_key_secret_arn)" --query SecretString --output text
   ```

   Share the tenant key over a secure channel — it is deliberately absent
   from the onboarding command and from every Terraform output.

   In self-signed mode also save the CA next to where developers run the
   command: `terraform output -raw collector_ca_pem > collector-ca.pem`

2. Each developer runs the onboarding command, e.g.:

   ```sh
   tokeniq sync configure --collector-url https://tokeniq.example.com --tenant-id acme
   ```

   pastes the tenant key at the prompt, and schedules `tokeniq sync`.

To rotate the tenant key, bump `kiro_tenant_key_version` and re-apply; every
enrolled machine must then re-run `tokeniq sync configure --force` with the
new key.

## Optional features

All off by default; each turns on with a flag plus its settings (see
`variables.tf` for the full contract):

- **LiteLLM intake** — `litellm_intake_enabled` + `litellm_events_bucket`.
  You own the bucket and must enable EventBridge notifications on it; the
  module only creates the rule, queue, and read grant.
- **CodeCommit live intake** — `git_codecommit_intake_enabled` +
  `codecommit_repos`. Cross-account: set `codecommit_account_id` and forward
  events onto the bus in `codecommit_cross_account_event_bus_arn`.
- **Git backfills** — `git_github_backfill_enabled` /
  `git_gitlab_backfill_enabled` / `git_codecommit_backfill_enabled`.
  GitHub/GitLab credentials are yours, supplied by Secrets Manager ARN — the
  module never owns a PAT or App key.
- **Session analyzer** — `session_analyzer_enabled` + an in-account
  OpenAI-compatible LLM endpoint and key secret.
- **Connectors** — `connectors` (secret ARNs per connection) and, optionally,
  `connector_push`; `github_connector` reuses the git collector's GitHub App.
  See [Connectors](#connectors).
- **Metadata export to the hosted plane** — `export_endpoint` +
  `export_tenant_key_secret_arn` (both vendor-supplied at onboarding);
  optionally `export_privatelink_service_name` for a private route. Only
  content-free metadata egresses; identity fields are plaintext or
  HMAC-pseudonymized per `export_identity_user_mode` / `export_identity_team_mode`.

## Connectors

The collector's connector runner polls third-party systems (Trello, Linear, and
more as they ship) from inside your account and exports only identifiers,
states, times and numbers. Credentials are yours: each connection reads its
own Secrets Manager secret, which you create and fill. The module takes only the
secret's ARN, never a value. The console's Data Sources page generates the
`aws secretsmanager create-secret` command and the module input for each
connector.

```hcl
module "tokeniq" {
  # ...

  connectors = {
    trello = {
      secret_arn = "arn:aws:secretsmanager:us-west-2:123456789012:secret:tokeniq/trello-AbCdEf"
      interval   = "15m"
      settings = {
        boards      = ["5f1a2b3c4d5e6f7a8b9c0d1e"]
        list_states = { Done = "qualified", "Won't do" = "scrap" }
      }
    }
    # One connector, several connections: name them and set connector.
    jira_eu = {
      connector            = "jira"
      base_url             = "https://acme-eu.atlassian.net"
      secret_arn           = "arn:aws:secretsmanager:eu-west-1:123456789012:secret:tokeniq/jira-eu-123456"
      kms_key_arn          = "arn:aws:kms:eu-west-1:123456789012:key/1234abcd-12ab-34cd-56ef-1234567890ab"
      rotate_refresh_token = true # own OAuth app (3LO): the runner writes rotated refresh tokens back
    }
  }
}
```

| Attribute | Meaning |
|---|---|
| key | Connection name, `^[a-z][a-z0-9_]{0,31}$`; the connector key unless `connector` is set |
| `connector` | Connector key, when the connection name differs |
| `enabled` | Default `true`. A disabled connection stays in the runner's config but never polls or reads its secret |
| `secret_arn` | Full secret ARN, including the 6-character suffix (`aws secretsmanager describe-secret --secret-id <name> --query ARN`). Any region |
| `kms_key_arn` | The secret's customer-managed KMS key, same region. Omit for `aws/secretsmanager` |
| `base_url` | https API root override (self-hosted, per-site instances) |
| `settings` | The connector's settings: strings, lists of strings or maps of strings |
| `interval` | Poll interval of at least `1m` in whole hours, minutes and seconds (`15m`, `1h30m`) |
| `rotate_refresh_token` | Default `false`. Set for `own_oauth_app` connections whose refresh tokens rotate (Jira 3LO, Linear auth code) |
| `role_arn`, `external_id` / `audience`, `service_account_email` | `iam_role` / `wif` identity instead of a secret. Validated, but the runner does not support identities yet (TIQ-710), so identity-only connections are left out of `TOKENIQ_CONNECTORS` (and get no grants) and a warning names them |

Unknown attributes are rejected (`scopes` is set on the vendor token, not here).
The variable is typed `any` because settings mix strings, lists and maps; the
module checks each attribute itself.

What the module does with it:

- Renders the collector's `TOKENIQ_CONNECTORS` env (output `connectors_env`) with
  only the fields the runner accepts: `connector`, `enabled`, `secret_arn`,
  `base_url`, `interval`, `settings`. The runner rejects unknown fields and
  connector keys it doesn't have built in, and the collector then fails to
  start, so match the collector image to the connectors you configure.
- Grants the collector **task** role `secretsmanager:GetSecretValue` on exactly
  the secrets of the connections that poll, `secretsmanager:PutSecretValue` and
  `secretsmanager:UpdateSecretVersionStage` only on those with
  `rotate_refresh_token` (the runner writes the rotated token under a private
  stage label, then moves `AWSCURRENT`), and, per customer-managed key,
  `kms:Decrypt` (plus `kms:GenerateDataKey` for rotating secrets) on that key
  only, through Secrets Manager in the secret's region and only for those
  secrets (`kms:EncryptionContext:SecretARN`). No wildcards.
- The secret and its KMS key may be created in the same root
  (`secret_arn = aws_secretsmanager_secret.x.arn`): whether a connection has a
  secret is decided by the attribute being set, so omit `secret_arn` /
  `kms_key_arn` rather than setting them to `null`. ARNs must be in the
  deployment's partition. The `kms:ViaService` value uses the partition's DNS
  suffix; for `aws-cn` (`amazonaws.com.cn`) it is unverified.

### GitHub connector

The `github` connector (Issues, Deployments and DORA metrics) uses the same
GitHub App as the git collector, so it needs no new credential. Add Issues:
Read-only and Deployments: Read-only to the App, have an organization owner
accept the new permissions, and set `github_connector`:

```hcl
module "tokeniq" {
  # ...
  git_github_app_id                     = "123456"
  git_github_app_private_key_secret_arn = "arn:aws:secretsmanager:us-west-2:123456789012:secret:tokeniq/github-app-key-AbCdEf"

  github_connector = {
    enabled = true
    org     = "acme" # github.com/<org>
    # interval                = "15m"
    # kms_key_arn             = "arn:aws:kms:us-west-2:123456789012:key/..." # the key secret's CMK, if any
    # base_url                = "https://github.acme.example/api/v3"         # GitHub Enterprise Server only
    # repos                   = ["acme/api", "acme/web"]                     # default: every repository of the installation
    # environments            = ["production", "staging"]                    # default: all
    # production_environments = ["production"]                               # default: production, prod
    # change_failure          = ["failure", "error", "rollback"]             # default: failure, error
    # backfill_from           = "2026-01-01T00:00:00Z"                       # default: 13 months back
  }
}
```

This adds a `github` connection to `connectors` with `secret_arn` set to
`git_github_app_private_key_secret_arn` and the `app_id` setting set to
`git_github_app_id`. The git collector reads that secret through the ECS
execution role, but the connector runner reads it at runtime with the
**task** role. So the module grants the task role
`secretsmanager:GetSecretValue` on that one secret, plus `kms:Decrypt` on
`kms_key_arn` (through Secrets Manager, for that secret only) when you set
it. The execution role's grant is unchanged. It doesn't need
`git_github_backfill_enabled`.

- Off by default. With it off, nothing in the plan changes.
- `git_github_app_private_key_secret_arn` must be the full ARN, including
  its 6-character suffix, and `git_github_app_id` the App's numeric ID.
- Use either `github_connector` or a `github` key in `connectors`, not both.
  A hand-written `connectors.github` pointing at the same secret gets the
  same grant; `github_connector` just fills it in from the git variables.
- If you rotate the App's key, update the one secret: the git collector
  picks it up on its next task start, and the runner re-reads it every 15
  minutes.
- The collector image must include the `github` connector (TIQ-683). The
  runner rejects connector keys it doesn't have, and the collector then
  fails to start.

### Egress

The collector's security group allows all outbound traffic, so nothing in the
module needs to change. If an egress proxy or firewall sits in front of your
private subnets, allow the API host of each connection (output
`connector_egress_hosts`), any token host the table lists, and Secrets Manager
in each secret's region (`secretsmanager.<region>.amazonaws.com`, or a VPC
endpoint).

The output follows the connection's settings the way the connector runner
does: `zendesk` and `salesforce` build the host from a setting (and refuse a
`base_url`), `datadog` picks it from `site`, and every other connector uses its
`base_url` host when set, else its default. It holds one host per connection:
the token hosts below are not in it. It is empty for a connector the module
knows no host for, and for a `zendesk` or `salesforce` connection without its
host setting (a check warns about that, and about a `base_url` on either).

| Connector | Hosts |
|---|---|
| `trello` | `api.trello.com` |
| `linear` | `api.linear.app` |
| `jira`, `jira_service_management` | `api.atlassian.com`, or your site (`<site>.atlassian.net`) as `base_url` for a classic API token; `auth.atlassian.com` for OAuth (`own_oauth_app`) |
| `github` | `api.github.com`, or your GitHub Enterprise Server `base_url` |
| `gitlab` (planned) | `gitlab.com`, or your self-managed `base_url` |
| `pagerduty` | `api.pagerduty.com`, or `api.eu.pagerduty.com` as `base_url` for the EU service region |
| `datadog` | `api.<site>` from the `site` setting (`api.datadoghq.com` by default, `api.datadoghq.eu`, `api.us3.datadoghq.com`, …) |
| `zendesk` | `<subdomain>.zendesk.com`, from the `subdomain` setting |
| `salesforce` (TIQ-689) | `<my_domain>.my.salesforce.com`, from the `my_domain` setting (`acme--dev.sandbox.my.salesforce.com` for `my_domain = "acme--dev.sandbox"`). The token endpoint is the same host unless the secret's optional `login_url` names `https://login.salesforce.com` or `https://test.salesforce.com`: then allow that host too. The module can't read the secret, so that host is never in the output. Add your NAT IPs to the integration user's allowed IP ranges if your org restricts login IPs. |
| `hubspot` | `api.hubapi.com` |
| `google_drive` | `www.googleapis.com` and `drive.googleapis.com`; `oauth2.googleapis.com` for the token |
| `docusign` | your account's base URI host as `base_url` (`na3.docusign.net`, `eu.docusign.net`, …; default `www.docusign.net`); `account.docusign.com` (or `account-d.docusign.com`, the `auth_server` setting) for the token |
| `cloudwatch`, `aws_codepipeline` (planned) | AWS service endpoints in the target region (role-based) |

### Push (optional)

`connector_push` routes events to one SQS queue the collector may read
(`sqs:ReceiveMessage` / `DeleteMessage` / `GetQueueAttributes` on that queue
only). Polling stays the source of truth; push only shortens latency. Each
source sets one of:

- `partner_event_source`: an EventBridge partner event source (PagerDuty,
  Datadog, Zendesk, …). Set up the vendor's EventBridge integration first so the
  source exists in your account. The module creates its partner event bus,
  unless you set `create_partner_event_bus = false` because the bus already
  exists.
- `aws_source`: an AWS service source on the default bus (`aws.codepipeline`,
  `aws.codebuild`, `aws.cloudwatch`, …), optionally narrowed by
  `detail_types`.

```hcl
  connector_push = {
    pagerduty    = { connection = "pagerduty", partner_event_source = "aws.partner/pagerduty.com/<account>/<name>" }
    codepipeline = { aws_source = "aws.codepipeline", detail_types = ["CodePipeline Pipeline Execution State Change"] }
  }
```

The runner's push consumer is not built yet (TIQ-694). Until it ships, the queue
fills and messages expire after 4 days, so leave `connector_push` empty (the
default) unless you are testing. The collector gets the queue URL as
`TOKENIQ_CONNECTORS_PUSH_SQS_QUEUE_URL` (provisional name). Partner payloads can
carry content such as titles; the consumer drops it, and it never leaves your
account. Rule names are `<name_prefix>-connector-push-<source>` and must fit
EventBridge's 64-character limit (validated). Events EventBridge cannot
deliver are retried for an hour, then dead-lettered to the push DLQ.


**Known limitation: omit unused attributes, don't set them to null.** Whether a connection has a secret or a KMS key is decided by whether `secret_arn` / `kms_key_arn` is *present*, so the ARN can be unknown at plan (a secret created in the same root). An explicit `null` is therefore rejected. A wrapper root whose own variable is typed (for example `map(object({ secret_arn = optional(string), … }))`) always passes `null` for unset attributes. Pass such connections through a `{ for k, v in var.x : k => { for a, val in v : a => val if val != null } }` filter, or use an untyped (`any`) variable.

## Key outputs

| Output | Purpose |
|---|---|
| `collector_endpoint` | Base URL developers point `tokeniq sync` at |
| `developer_onboarding_command` | Paste-ready `tokeniq sync configure` one-liner (key excluded) |
| `kiro_tenant_key_secret_arn` | Where the tenant key lives — read out-of-band |
| `collector_ca_pem` | CA to distribute in self-signed mode (sensitive) |
| `nlb_dns_name` | Raw NLB DNS name (stable across redeploys) |
| `connectors_env` | The rendered `TOKENIQ_CONNECTORS` (secret ARNs only) |
| `connector_egress_hosts` | API host per polling connection, for egress allowlists |
| `connector_push_queue_url` | Connector push queue (empty unless `connector_push` is set) |
| `gateway_redis_endpoint` | Bundled gateway Redis `host:port` (empty unless `gateway_redis_mode = "bundled"`) |

## Operational notes

- **The data service is a single writer by design.** Its ASG must stay at
  1/1/1 and its EBS volume is AZ-pinned and `prevent_destroy`. Deploys
  overlap two tasks on the same host briefly — the default `t3.large`
  accommodates that; don't shrink it below two concurrent tasks.
- **Secrets never transit Terraform outputs.** The tenant key is written to
  Secrets Manager with a write-only argument and never lands in state. The
  self-signed TLS private key *does* live in state (Terraform `tls` provider
  semantics) — protect your state backend accordingly.
- Services may crashloop briefly on first apply until the ingress module
  writes the TLS secret versions; they recover within the same apply.

## Development

CI runs `terraform fmt -check -recursive`, `terraform validate` on the
root and every example, and `terraform test` (plan-only tests under
`tests/`, with the AWS provider mocked; no credentials needed). Run them
locally before pushing.

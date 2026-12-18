# --- Connectors (TIQ-680) ---
# Renders var.connectors to the collector's TOKENIQ_CONNECTORS env in the
# runner's ConnectionConfig shape (tokeniq-platform pkg/connector/config.go),
# and derives the secret ARNs the collector task role may read or write.
#
# The runner decodes TOKENIQ_CONNECTORS with DisallowUnknownFields, and the
# collector refuses to start on an unknown field, an unknown connector key, or
# an enabled connection without secret_arn. So only the fields it accepts
# today are rendered: connector, enabled, secret_arn, base_url, interval and
# settings. kms_key_arn and rotate_refresh_token drive IAM only.

locals {
  # The optional `github` connection from the git collector's GitHub App
  # (var.github_connector, TIQ-748): the App's key secret and App ID, so the
  # runner reads the same secret with the task role. The ECS execution role's
  # read of that secret (git backfill) is unrelated and unchanged. Empty when
  # off, so existing plans don't change.
  github_connection = {
    for name, c in {
      github = merge(
        {
          secret_arn = var.git_github_app_private_key_secret_arn
          settings = merge(
            { org = var.github_connector.org, app_id = var.git_github_app_id },
            {
              for k, v in {
                repos                   = var.github_connector.repos
                environments            = var.github_connector.environments
                production_environments = var.github_connector.production_environments
                change_failure          = var.github_connector.change_failure
                backfill_from           = var.github_connector.backfill_from
              } : k => v if v != null
            },
          )
        },
        { for k, v in {
          kms_key_arn = var.github_connector.kms_key_arn
          base_url    = var.github_connector.base_url
          interval    = var.github_connector.interval
        } : k => v if v != null },
      )
    } : name => c if var.github_connector.enabled
  }

  # Every connection: var.connectors plus the github_connector one (the
  # variable rejects both naming github).
  connectors_all = merge(var.connectors, local.github_connection)

  # Identity auth (role_arn / external_id / audience / service_account_email)
  # is not in the runner's ConnectionConfig yet (TIQ-710). Until it is, the
  # identity fields are not rendered and identity-only connections are left
  # out of TOKENIQ_CONNECTORS: the runner rejects a connection without
  # secret_arn when enabled, and a connector key it lacks (cloudwatch,
  # aws_codepipeline) even when disabled, and either stops the collector
  # starting. Flip this when the runner accepts the fields.
  connectors_runner_identity = false

  # Normalised connections: every attribute present, typed, null when unset.
  # Whether a connection has a secret or key comes from the attribute being
  # set (contains(keys(c), ...)), never from its value: a secret created in
  # the caller's root has an unknown ARN at plan time, and every count and
  # filter below must still be known. Explicit nulls are rejected by the
  # variable's validation. enabled = null means the default.
  connections = {
    for name, c in local.connectors_all : name => {
      connector             = try(c.connector, null)
      enabled               = tobool(try(coalesce(c.enabled, true), true))
      has_secret            = contains(keys(c), "secret_arn")
      has_kms_key           = contains(keys(c), "kms_key_arn")
      secret_arn            = try(c.secret_arn, null)
      kms_key_arn           = try(c.kms_key_arn, null)
      base_url              = try(c.base_url, null)
      interval              = try(c.interval, null)
      rotate_refresh_token  = tobool(try(coalesce(c.rotate_refresh_token, false), false))
      role_arn              = try(c.role_arn, null)
      external_id           = try(c.external_id, null)
      audience              = try(c.audience, null)
      service_account_email = try(c.service_account_email, null)
      identity_only         = !contains(keys(c), "secret_arn")
    }
  }

  # Settings as JSON objects. Each value is a string, a list of strings or a
  # map of strings; numbers and bools are sent as strings (the runner's
  # settings are string-typed). Built per value as JSON text because a
  # Terraform conditional cannot return different types.
  connection_settings = {
    for name, c in local.connectors_all : name => jsondecode(
      length(try(c.settings, {})) == 0 ? "{}" : "{${join(",", [
        for k, v in c.settings : "${jsonencode(k)}:${can(tostring(v)) ? jsonencode(tostring(v)) : can(tolist(v)) ? jsonencode([for e in v : tostring(e)]) : jsonencode({ for mk, e in v : mk => tostring(e) })}"
      ])}}"
    )
  }

  # A connection the runner can run: enabled, and with a secret unless the
  # runner takes identities.
  connection_runs = {
    for name, c in local.connections : name => c.enabled && (!c.identity_only || local.connectors_runner_identity)
  }

  connectors_rendered = {
    for name, c in local.connections : name => merge(
      { enabled = local.connection_runs[name] },
      c.connector == null ? {} : { connector = c.connector },
      c.has_secret ? { secret_arn = c.secret_arn } : {},
      c.base_url == null ? {} : { base_url = c.base_url },
      c.interval == null ? {} : { interval = c.interval },
      length(local.connection_settings[name]) == 0 ? {} : { settings = local.connection_settings[name] },
      local.connectors_runner_identity ? {
        for k, v in {
          role_arn              = c.role_arn
          external_id           = c.external_id
          audience              = c.audience
          service_account_email = c.service_account_email
        } : k => v if v != null
      } : {},
    ) if !c.identity_only || local.connectors_runner_identity
  }

  # Empty when nothing is configured: the collector then gets no
  # TOKENIQ_CONNECTORS at all (it requires the data service when it is set).
  connectors_env = length(local.connectors_rendered) == 0 ? "" : jsonencode(local.connectors_rendered)

  # IAM inputs: only connections that will poll read their secret, and only
  # rotating own_oauth_app connections may write it.
  # The bool gates the policy's count (plan-known); the ARN lists only fill
  # its body, so they may be unknown until apply.
  connector_secrets_enabled = anytrue([
    for name, c in local.connections : local.connection_runs[name] && c.has_secret
  ])
  connector_read_secret_arns = distinct([
    for name, c in local.connections : c.secret_arn if local.connection_runs[name] && c.has_secret
  ])
  connector_write_secret_arns = distinct([
    for name, c in local.connections : c.secret_arn if local.connection_runs[name] && c.has_secret && c.rotate_refresh_token
  ])
  connector_kms_grants = [
    for name, c in local.connections : {
      key_arn    = c.kms_key_arn
      secret_arn = c.secret_arn
      write      = c.rotate_refresh_token
    } if local.connection_runs[name] && c.has_secret && c.has_kms_key
  ]

  # Hosts the collector calls per running connection, as the runner picks its
  # API root (tokeniq-platform pkg/connectors/specs, Spec.BaseURLFor):
  #   - zendesk and salesforce build the host from a setting (base_url_host)
  #     and refuse a base_url override: <subdomain>.zendesk.com and
  #     <my_domain>.my.salesforce.com (my_domain may be acme--dev.sandbox).
  #     Both settings are lower-cased by the runner.
  #   - otherwise the base_url host, when set;
  #   - datadog picks api.<site> from its site setting (base_url_by);
  #   - else the connector's default API root.
  # Connectors not listed have no default the module knows (empty): set
  # base_url or see the README egress table. Token and auth hosts other than
  # the API host (salesforce login_url, Atlassian or Google OAuth) are in the
  # README only.
  connector_default_hosts = {
    datadog                 = "api.datadoghq.com"
    docusign                = "www.docusign.net"
    github                  = "api.github.com"
    google_drive            = "www.googleapis.com"
    hubspot                 = "api.hubapi.com"
    jira                    = "api.atlassian.com"
    jira_service_management = "api.atlassian.com"
    linear                  = "api.linear.app"
    pagerduty               = "api.pagerduty.com"
    trello                  = "api.trello.com"
  }
  connector_setting_hosts = {
    zendesk    = { setting = "subdomain", suffix = ".zendesk.com" }
    salesforce = { setting = "my_domain", suffix = ".my.salesforce.com" }
  }
  connector_types = {
    for name, c in local.connections : name => coalesce(c.connector, name)
  }
  # The setting a host is built from, lower-cased; "" when unset (the runner
  # then refuses the connection) or when the connector builds no host.
  connector_host_settings = {
    for name, t in local.connector_types : name => (
      contains(keys(local.connector_setting_hosts), t)
      ? lower(try(tostring(local.connection_settings[name][local.connector_setting_hosts[t].setting]), ""))
      : ""
    )
  }
  connector_egress_hosts = {
    for name, c in local.connections : name => (
      contains(keys(local.connector_setting_hosts), local.connector_types[name]) ? (
        local.connector_host_settings[name] == "" ? "" : "${local.connector_host_settings[name]}${local.connector_setting_hosts[local.connector_types[name]].suffix}"
      ) :
      c.base_url != null ? regex("^https://([^/:]+)", c.base_url)[0] :
      local.connector_types[name] == "datadog" && try(tostring(local.connection_settings[name].site), "") != "" ? "api.${local.connection_settings[name].site}" :
      lookup(local.connector_default_hosts, local.connector_types[name], "")
    ) if local.connection_runs[name]
  }
}

data "aws_partition" "current" {}

module "connector_push" {
  count  = length(var.connector_push) > 0 ? 1 : 0
  source = "./modules/connector-push"

  name_prefix = var.name_prefix
  sources     = var.connector_push
}

# Identity-only connections wait for the runner (TIQ-710).
check "connectors_identity_pending" {
  assert {
    condition = local.connectors_runner_identity || length([
      for name, c in local.connections : name if c.enabled && c.identity_only
    ]) == 0
    error_message = "connectors: ${join(", ", [for name, c in local.connections : name if c.enabled && c.identity_only])} authenticate by identity (role_arn / audience), which the connector runner does not support yet (TIQ-710); they are left out of TOKENIQ_CONNECTORS until it does."
  }
}

# A push source should name a configured connection.
check "connector_push_connections" {
  assert {
    condition = alltrue([
      for k, s in var.connector_push : s.connection == null || contains(keys(local.connectors_all), coalesce(s.connection, "-"))
    ])
    error_message = "connector_push: connection must name a key of connectors."
  }
}

# zendesk and salesforce build their host from a setting and the runner
# refuses a base_url override (the connection reports invalid_config).
check "connectors_setting_hosts" {
  assert {
    condition = length([
      for name, c in local.connections : name
      if local.connection_runs[name] && contains(keys(local.connector_setting_hosts), local.connector_types[name]) && (c.base_url != null || local.connector_host_settings[name] == "")
    ]) == 0
    error_message = "connectors: ${join(", ", [for name, c in local.connections : name if local.connection_runs[name] && contains(keys(local.connector_setting_hosts), local.connector_types[name]) && (c.base_url != null || local.connector_host_settings[name] == "")])} build their host from a setting (zendesk: subdomain, salesforce: my_domain): set it, and remove base_url, which the runner refuses."
  }
}

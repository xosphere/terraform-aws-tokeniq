# Data plane with connectors: the collector polls Trello and Linear from
# inside your account with credentials you own (Secrets Manager secrets you
# create and fill; the module only takes their ARNs), and exports only
# identifiers, states, times and numbers.
#
# Create each secret first, typing the values at the prompt, for example:
#
#   aws secretsmanager create-secret --name tokeniq/trello \
#     --secret-string file:///dev/stdin   # {"key": "...", "token": "..."}
#
# then pass the full ARN it prints (with its 6-character suffix).

terraform {
  required_version = ">= 1.11"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 5.83"
    }
  }
}

provider "aws" {
  region = var.region
}

module "tokeniq" {
  source = "../.."

  vpc_id             = var.vpc_id
  private_subnet_ids = var.private_subnet_ids

  tenant_id      = var.tenant_id
  image_registry = var.image_registry

  tls_mode            = "acm"
  acm_certificate_arn = var.acm_certificate_arn
  dns_name            = var.dns_name
  route53_zone_id     = var.route53_zone_id

  connectors = {
    trello = {
      secret_arn = var.trello_secret_arn
      interval   = "15m"
      settings = {
        boards = var.trello_boards
        # List name (or ID) to task state; lists not named stay open.
        list_states = { Done = "qualified", "Won't do" = "scrap" }
      }
    }
    linear = {
      secret_arn = var.linear_secret_arn
      settings = {
        teams = ["ENG"]
      }
    }
  }
}

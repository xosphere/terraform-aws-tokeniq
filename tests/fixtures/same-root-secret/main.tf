# Test fixture (tests/connectors.tftest.hcl): a caller that creates the
# connection secret and its KMS key in the same root, so their ARNs are
# unknown at plan time on the first apply.

variable "rotate" {
  type    = bool
  default = false
}

resource "aws_kms_key" "connector" {}

resource "aws_secretsmanager_secret" "trello" {
  name       = "tokeniq/trello"
  kms_key_id = aws_kms_key.connector.arn
}

module "tokeniq" {
  source = "../../.."

  vpc_id             = "vpc-0123456789abcdef0"
  private_subnet_ids = ["subnet-0123456789abcdef0", "subnet-0123456789abcdef1"]
  tenant_id          = "acme"
  image_registry     = "111122223333.dkr.ecr.us-west-2.amazonaws.com"
  tls_mode           = "self_signed"

  connectors = {
    trello = {
      secret_arn           = aws_secretsmanager_secret.trello.arn
      kms_key_arn          = aws_kms_key.connector.arn
      rotate_refresh_token = var.rotate
    }
  }
}

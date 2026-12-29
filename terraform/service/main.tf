# Deploys one service to one env, from the service.yaml in its repo.
# The pipeline passes the state location, credentials and region.
terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }

  backend "s3" {}
}

provider "aws" {
  default_tags {
    tags = {
      Project     = "mdg"
      Environment = var.env
      Service     = var.service
      ManagedBy   = "terraform"
    }
  }
}

locals {
  base   = yamldecode(file(var.config_file))
  over   = merge(try(local.base.environments[var.env], null), {}) # {} when the env is missing or blank
  config = merge(local.base, local.over)

  # no default: every service must choose its cluster
  cluster = try(local.config.cluster, null) == null ? "" : local.config.cluster
}

module "service" {
  source = "git::https://github.com/mitdo-garden/mdg-infra-terraform-modules.git//ecs-service?ref=v0.21.0"

  service = var.service
  env     = var.env
  image   = var.image
  cluster = local.cluster

  port         = try(local.config.port, null)
  health_check = try(local.config.health_check, "/health")
  public_paths = try(local.config.public_paths, [])

  container_health_check = try(local.config.container_health_check, null)

  cpu      = try(local.config.cpu, 256)
  memory   = try(local.config.memory, 512)
  replicas = try(local.config.replicas, 1)
  secrets  = try(local.config.secrets, [])

  secrets_arn = var.secrets_arn

  environment = merge(
    try(local.base.env, {}),
    try(local.over.env, {}),
    var.infra_env,
  )
}

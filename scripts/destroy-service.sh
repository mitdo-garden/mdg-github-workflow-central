#!/usr/bin/env bash
# Run by ops on their own computer: permanently removes one service from one env.
# Deletes its ECS service, route, logs, and everything in its .infra/ folder (queues with their messages).
# Keeps its GitHub repo, images and roles: those belong to mdg-infra-core.
#   ./destroy-service.sh <service> <dev|prd>
# It does not ask for confirmation: deleting starts right away.
# Needs terraform, aws, jq and the AWS profile mdg-shared.
set -euo pipefail

service="${1:?Usage: $0 <service> <dev|prd>}"
target="${2:?Usage: $0 <service> <dev|prd>}"
[[ "$target" == dev || "$target" == prd ]] || { echo "env must be dev or prd"; exit 1; }

config="$(cd "$(dirname "$0")/.." && pwd)/config.json"
get() { jq -er ".$1" "$config"; }
profile="${AWS_PROFILE:-mdg-shared}"
bucket="$(get state_bucket)"
region="$(get shared.region)"

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

credentials="$(aws sts assume-role --profile "$profile" --role-session-name "destroy-$target" \
  --role-arn "arn:aws:iam::$(get "$target.account"):role/MdgOrgAccountAccessRole" \
  --query 'Credentials.[AccessKeyId,SecretAccessKey,SessionToken]' --output text)"

# An empty configuration: Terraform takes what to delete from the saved state
prepare() { # state name
  local key="services/$service/$target/$1.tfstate"
  aws s3api head-object --profile "$profile" --region "$region" --bucket "$bucket" --key "$key" >/dev/null ||
    { echo "No state at $key. Check the service name."; exit 1; }
  mkdir "$work/$1"
  cat > "$work/$1/main.tf" <<TF
terraform {
  backend "s3" {
    bucket       = "$bucket"
    key          = "$key"
    region       = "$region"
    profile      = "$profile"
    encrypt      = true
    use_lockfile = true
  }
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

provider "aws" {
  region              = "$(get "$target.region")"
  allowed_account_ids = ["$(get "$target.account")"]
}
TF
  terraform -chdir="$work/$1" init -input=false >/dev/null
  terraform -chdir="$work/$1" plan -destroy -input=false -out=tfplan >/dev/null
  terraform -chdir="$work/$1" show -json tfplan | jq -r '.resource_changes[]? | select(.change.actions | index("delete")) | "  - \(.address)  \(.change.before.name // "")"'
}

unset AWS_PROFILE
read -r AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN <<<"$credentials"
export AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_SESSION_TOKEN

echo "Permanently deleting $service in $target:"
prepare service
prepare infra

terraform -chdir="$work/service" apply -input=false tfplan
terraform -chdir="$work/infra" apply -input=false tfplan
echo "$service is removed from $target."

#!/usr/bin/env bash
# plan or apply one service in one env: first its .infra/ folder, then its ECS service.
# Input: PLATFORM SERVICE TARGET VERSION RUNNER_TEMP, and the service repo in ./app.
set -euo pipefail

get() { jq -er ".$1" "$PLATFORM/config.json"; }

infra="$PWD/app/.infra"
service="$PLATFORM/terraform/service"
infra_env="$RUNNER_TEMP/infra-env.tfvars.json"
image="$(get shared.account).dkr.ecr.$(get shared.region).amazonaws.com/mdg/$SERVICE:$VERSION"

# both folders use the same AWS provider: download it once
export TF_PLUGIN_CACHE_DIR="$RUNNER_TEMP/terraform-plugins" TF_PLUGIN_CACHE_MAY_BREAK_DEPENDENCY_LOCK_FILE=true
mkdir -p "$TF_PLUGIN_CACHE_DIR"

init() { # folder, state name
  terraform -chdir="$1" init -input=false -reconfigure \
    -backend-config="bucket=$(get state_bucket)" \
    -backend-config="key=services/$SERVICE/$TARGET/$2.tfstate" \
    -backend-config="region=$(get shared.region)" \
    -backend-config=profile=shared \
    -backend-config=encrypt=true \
    -backend-config=use_lockfile=true
}

plan_infra() {
  terraform -chdir="$infra" plan -input=false -out=tfplan -var "name=mdg-$TARGET-$SERVICE"
}

plan_service() {
  # what .infra/ gives to the app; empty before its first apply
  terraform -chdir="$infra" output -json | jq '{infra_env: (.env.value // {}), secrets_arn: .secrets_arn.value}' > "$infra_env"
  terraform -chdir="$service" plan -input=false -out=tfplan -var-file="$infra_env" \
    -var "service=$SERVICE" -var "env=$TARGET" -var "image=$image" -var "config_file=$PWD/app/service.yaml"
}

case "$1" in
  plan)
    init "$infra" infra
    init "$service" service
    echo "::group::.infra/ in $TARGET"; plan_infra; echo "::endgroup::"
    echo "::group::ECS service in $TARGET"; plan_service; echo "::endgroup::"
    # listed in the approval request
    for folder in "$infra" "$service"; do
      terraform -chdir="$folder" show -json tfplan |
        jq -r '.resource_changes[]? | select(.change.actions | index("delete")) | "- `\(.address)`"'
    done > "$RUNNER_TEMP/deletes.txt"
    ;;
  apply)
    terraform -chdir="$infra" apply -input=false tfplan
    plan_service # again, now with the final output of .infra/
    terraform -chdir="$service" apply -input=false tfplan

    cluster="$(terraform -chdir="$service" output -raw cluster_arn)"
    # Does not wait for the app to start. ECS goes back to the previous version by itself if it cannot start.
    # If there was none to go back to, the service stays failed: running this again starts it once more.
    state="$(aws ecs describe-services --cluster "$cluster" --services "$SERVICE" --output text \
      --query "services[0].deployments[?status=='PRIMARY'].rolloutState | [0]")"
    if [ "$state" = FAILED ]; then
      aws ecs update-service --cluster "$cluster" --service "$SERVICE" --force-new-deployment --query service.status --output text > /dev/null
    fi
    echo "::notice::$SERVICE $VERSION is starting in $TARGET. Check it in ECS, or in the log group /mdg/$TARGET/$SERVICE."
    ;;
  *)
    echo "::error::Unknown command $1"
    exit 1
    ;;
esac

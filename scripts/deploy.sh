#!/usr/bin/env bash
# plan, apply, plan-destroy or destroy one service in one env.
# Creates its infra/ folder first, then its ECS service. Destroys in reverse order.
# Input: PLATFORM SERVICE TARGET VERSION (not for destroy) RUNNER_TEMP, and the service repo in ./app.
set -euo pipefail

get() { jq -er ".$1" "$PLATFORM/config.json"; }

infra="$PWD/app/infra"
service="$PLATFORM/terraform/service"
infra_env="$RUNNER_TEMP/infra-env.tfvars.json"
image="$(get shared.account).dkr.ecr.$(get shared.region).amazonaws.com/mdg/$SERVICE:${VERSION:-none}"

init() { # folder, state name
  terraform -chdir="$1" init -input=false -reconfigure \
    -backend-config="bucket=$(get state_bucket)" \
    -backend-config="key=services/$SERVICE/$TARGET/$2.tfstate" \
    -backend-config="region=$(get shared.region)" \
    -backend-config=profile=shared \
    -backend-config=encrypt=true \
    -backend-config=use_lockfile=true
}

plan_infra() { # extra plan options
  terraform -chdir="$infra" plan "$@" -input=false -out=tfplan -var "name=mdg-$TARGET-$SERVICE"
}

plan_service() { # extra plan options
  # what infra/ gives to the app; empty before its first apply
  terraform -chdir="$infra" output -json | jq '{infra_env: (.env.value // {})}' > "$infra_env"
  terraform -chdir="$service" plan "$@" -input=false -out=tfplan -var-file="$infra_env" \
    -var "service=$SERVICE" -var "env=$TARGET" -var "image=$image" -var "config_file=$PWD/app/service.yaml"
}

case "$1" in
  plan | plan-destroy)
    options=()
    if [ "$1" = plan-destroy ]; then options=(-destroy); fi
    init "$infra" infra
    init "$service" service
    echo "::group::infra/ in $TARGET"; plan_infra ${options[@]+"${options[@]}"}; echo "::endgroup::"
    echo "::group::ECS service in $TARGET"; plan_service ${options[@]+"${options[@]}"}; echo "::endgroup::"
    # listed in the approval request
    for folder in "$infra" "$service"; do
      terraform -chdir="$folder" show -json tfplan |
        jq -r '.resource_changes[]? | select(.change.actions | index("delete")) | "- `\(.address)`"'
    done > "$RUNNER_TEMP/deletes.txt"
    ;;
  apply)
    terraform -chdir="$infra" apply -input=false tfplan
    plan_service # again, now with the final output of infra/
    terraform -chdir="$service" apply -input=false tfplan

    cluster="mdg-$TARGET-mitdo-cluster"
    echo "Waiting until $SERVICE $VERSION is running"
    aws ecs wait services-stable --cluster "$cluster" --services "$SERVICE"
    wanted="$(terraform -chdir="$service" output -raw task_definition_arn)"
    running="$(aws ecs describe-services --cluster "$cluster" --services "$SERVICE" \
      --query "services[0].deployments[?status=='PRIMARY'].taskDefinition | [0]" --output text)"
    if [ "$running" != "$wanted" ]; then
      echo "::error::$VERSION did not start, so ECS went back to the previous version. See the log group /mdg/$TARGET/$SERVICE."
      exit 1
    fi
    echo "$SERVICE $VERSION is running in $TARGET"
    ;;
  destroy)
    terraform -chdir="$service" apply -input=false tfplan
    terraform -chdir="$infra" apply -input=false tfplan
    echo "$SERVICE is removed from $TARGET"
    ;;
  *)
    echo "::error::Unknown command $1"
    exit 1
    ;;
esac

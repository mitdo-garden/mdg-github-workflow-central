#!/usr/bin/env bash
# plan or apply one service in one env: first its .infra/ folder, then its ECS service.
# Input: PLATFORM SERVICE TARGET VERSION RUNNER_TEMP, and the service repo in ./app.
set -euo pipefail

get() { jq -er ".$1" "$PLATFORM/config.json"; }

infra="$PWD/app/.infra"
service="$PLATFORM/terraform/service"
infra_env="$RUNNER_TEMP/infra-env.tfvars.json"
image="$(get shared.account).dkr.ecr.$(get shared.region).amazonaws.com/mdg/$SERVICE:$VERSION"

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
  terraform -chdir="$infra" output -json | jq '{infra_env: (.env.value // {})}' > "$infra_env"
  terraform -chdir="$service" plan -input=false -out=tfplan -var-file="$infra_env" \
    -var "service=$SERVICE" -var "env=$TARGET" -var "image=$image" -var "config_file=$PWD/app/service.yaml"
}

# Waits until ECS has finished the deployment. When ECS gives up and has no older version to go back to,
# starts the app again: a wrong secret can be corrected in Parameter Store while this runs.
wait_for_service() { # cluster
  local state running shown="" deadline=$((SECONDS + ${WAIT_MINUTES:-20} * 60))
  while true; do
    read -r state running < <(aws ecs describe-services --cluster "$1" --services "$SERVICE" --output text \
      --query "services[0].[deployments[?status=='PRIMARY'].rolloutState | [0], runningCount]")
    [ "$state" != COMPLETED ] || return 0
    if [ "$SECONDS" -ge "$deadline" ]; then
      echo "::error::$SERVICE $VERSION did not start in time. See the log group /mdg/$TARGET/$SERVICE. After the fix, choose \"Re-run failed jobs\"."
      return 1
    fi
    if [ "$state" = FAILED ] && [ "$running" = 0 ]; then
      [ -n "$shown" ] || echo "::warning::$SERVICE stops right after it starts. See the log group /mdg/$TARGET/$SERVICE. Trying again; if a secret is wrong, correct it now in Parameter Store."
      shown=yes
      echo "Starting $SERVICE $VERSION again"
      aws ecs update-service --cluster "$1" --service "$SERVICE" --force-new-deployment --query service.status --output text > /dev/null
    fi
    sleep "${POLL_SECONDS:-15}"
  done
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
    echo "Waiting until $SERVICE $VERSION is running"
    wait_for_service "$cluster"
    wanted="$(terraform -chdir="$service" output -raw task_definition_arn)"
    running="$(aws ecs describe-services --cluster "$cluster" --services "$SERVICE" \
      --query "services[0].deployments[?status=='PRIMARY'].taskDefinition | [0]" --output text)"
    if [ "$running" != "$wanted" ]; then
      echo "::error::$VERSION did not start, so ECS went back to the previous version. See the log group /mdg/$TARGET/$SERVICE."
      exit 1
    fi
    echo "$SERVICE $VERSION is running in $TARGET"
    ;;
  *)
    echo "::error::Unknown command $1"
    exit 1
    ;;
esac

#!/usr/bin/env bash
# Decides from the GitHub event what to do. Run in the service repo.
# Input: SERVICE EVENT REF PR_NUMBER INPUT_ACTION INPUT_ENV INPUT_VERSION.
# Output: mode (build, plan, deploy or destroy), envs, version, publish.
set -euo pipefail

fail() { echo "::error::$1"; exit 1; }
check_version() { [[ "$1" =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]] || fail "'$1' is not a version like 1.0.0"; }

[[ "$SERVICE" =~ ^[a-z][a-z0-9-]*$ ]] || fail "Unexpected service name '$SERVICE'"

mode=build envs='[]' version='' publish=false
case "$EVENT:$REF" in
  pull_request:*)
    mode=plan envs='["dev","prd"]' version="pr-$PR_NUMBER" ;;
  push:refs/heads/main) ;;
  push:refs/tags/*)
    version="${REF#refs/tags/}"
    check_version "$version"
    git merge-base --is-ancestor HEAD origin/main || fail "Tag $version is not on main. Merge first, then tag."
    mode=deploy envs='["dev","prd"]' publish=true ;;
  workflow_dispatch:refs/heads/main)
    case "$INPUT_ENV" in
      all) envs='["dev","prd"]' ;;
      dev | prd) envs="[\"$INPUT_ENV\"]" ;;
      *) fail "Unknown env '$INPUT_ENV'" ;;
    esac
    case "$INPUT_ACTION" in
      deploy)
        version="$INPUT_VERSION"
        check_version "$version"
        mode=deploy ;;
      destroy) mode=destroy ;;
      *) fail "Unknown action '$INPUT_ACTION'" ;;
    esac ;;
  workflow_dispatch:*) fail "Start manual runs from main" ;;
  *) fail "Nothing to do for $EVENT on $REF" ;;
esac

printf 'mode=%s\nenvs=%s\nversion=%s\npublish=%s\n' "$mode" "$envs" "$version" "$publish" | tee -a "$GITHUB_OUTPUT"

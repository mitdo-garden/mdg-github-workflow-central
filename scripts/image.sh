#!/usr/bin/env bash
# Publishes the image of the checked-out commit to the shared ECR. Run in the service repo.
#   main   builds it once, as sha-<commit>
#   tag    adds the version to that same image; builds only if main has not (yet) published it
# Input: SERVICE VERSION (empty on main) PLATFORM GITHUB_RUN_ATTEMPT, AWS profile "shared".
set -euo pipefail

export AWS_PROFILE=shared
region=$(jq -er .shared.region "$PLATFORM/config.json")
registry="$(jq -er .shared.account "$PLATFORM/config.json").dkr.ecr.$region.amazonaws.com"
repository="mdg/$SERVICE"
commit_tag="sha-$(git rev-parse HEAD)"

ecr() { aws ecr "$1" --region "$region" --repository-name "$repository" "${@:2}"; }
exists() { ecr describe-images --image-ids "imageTag=$1" >/dev/null 2>&1; }

if [ -n "$VERSION" ] && exists "$VERSION"; then
  if [ "$GITHUB_RUN_ATTEMPT" -gt 1 ]; then echo "$VERSION was already pushed"; exit 0; fi
  echo "::error::Version $VERSION already exists. Use a new version."
  exit 1
fi

if exists "$commit_tag"; then
  if [ -z "$VERSION" ]; then echo "$commit_tag was already pushed"; exit 0; fi
  read -r digest type <<< "$(ecr describe-images --image-ids "imageTag=$commit_tag" \
    --query 'imageDetails[0].[imageDigest,imageManifestMediaType]' --output text)"
  manifest=$(ecr batch-get-image --image-ids "imageDigest=$digest" --accepted-media-types "$type" \
    --query 'images[0].imageManifest' --output text)
  # ECR refuses this if the manifest is not exactly the one behind the digest
  ecr put-image --image-tag "$VERSION" --image-digest "$digest" \
    --image-manifest "$manifest" --image-manifest-media-type "$type" >/dev/null
  echo "$VERSION is the image already built on main: $commit_tag ($digest)"
  exit 0
fi

image="$registry/$repository:${VERSION:-$commit_tag}"
docker build -t "$image" .
aws ecr get-login-password --region "$region" | docker login -u AWS --password-stdin "$registry"
docker push "$image"

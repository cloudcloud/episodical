#!/usr/bin/env bash

set -euo pipefail

repo="packages.buildkite.com/cloudcloud/episodical"
image="${repo}/episodical"
build="${BUILDKITE_BUILD_NUMBER}"

tag=""
if [[ -n "${BUILDKITE_TAG:-}" ]]; then
  # Release build: the git tag is the version, in the form vX.Y.Z.
  if [[ ! "${BUILDKITE_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "Tag '${BUILDKITE_TAG}' is not in the form vX.Y.Z, refusing to publish."
    exit 1
  fi

  version="${BUILDKITE_TAG#v}"
  mix_version="$(sed -n -E 's/^[[:space:]]*version:[[:space:]]*"([^"]+)".*/\1/p' mix.exs | head -n 1)"

  if [[ "${version}" != "${mix_version}" ]]; then
    echo "Tag '${BUILDKITE_TAG}' does not match the version in mix.exs ('${mix_version}')."
    exit 1
  fi

  tag="${version}"
elif [[ "${BUILDKITE_PULL_REQUEST:-false}" != "false" ]]; then
  tag="pr-${build}"
elif [[ "${BUILDKITE_BRANCH:-}" != "main" ]]; then
  tag="build-${build}"
else
  tag="latest"
fi

buildkite-agent oidc request-token \
  --audience "https://${repo}" \
  --lifetime 300 |
  docker login \
    "${repo}" \
    --username buildkite \
    --password-stdin

# Versions are immutable: never overwrite one that has already been published.
if [[ -n "${BUILDKITE_TAG:-}" ]] && docker manifest inspect "${image}:${tag}" >/dev/null 2>&1; then
  echo "${image}:${tag} has already been published, refusing to overwrite it."
  exit 1
fi

labels=(
  --label "org.opencontainers.image.version=${tag}"
  --label "org.opencontainers.image.revision=${BUILDKITE_COMMIT:-unknown}"
)

# Prime the cache!
docker pull "${image}:latest" || true

# Build and push!
docker build --push "${labels[@]}" -t "${image}:${tag}" -f Dockerfile .
docker build --push "${labels[@]}" --build-arg MIX_ENV=sandbox -t "${image}:${tag}-dev" -f Dockerfile.test .

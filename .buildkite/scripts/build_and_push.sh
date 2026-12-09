#!/usr/bin/env bash

repo="packages.buildkite.com/cloudcloud/episodical"

buildkite-agent oidc request-token \
  --audience "https://${repo}" \
  --lifetime 300 |
  docker login \
    "${repo}" \
    --username buildkite \
    --password-stdin

build="${BUILDKITE_BUILD_NUMBER}"

tag=""
if [[ "${BUILDKITE_PULL_REQUEST:-false}" == "true" ]]; then
  tag="pr-${build}"
elif [[ "${BUILDKITE_BRANCH:-}" != "main" ]]; then
  tag="build-${build}"
else
  tag="latest"
fi

# Prime the cache!
docker pull "${repo}/episodical:latest"

# Build and push!
docker build --push -t "${repo}/episodical:${tag}" -f Dockerfile .
docker build --push --build-arg MIX_ENV=sandbox -t "${repo}/episodical:${tag}-dev" -f Dockerfile.test .

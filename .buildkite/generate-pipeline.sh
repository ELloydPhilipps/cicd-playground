#!/usr/bin/env bash
# Demo 3: dynamic pipeline
# Runs inside the build, discovers services/*/service.conf and writes
# a group of steps for each one. Pipe the output to:
#   buildkite-agent pipeline upload
set -euo pipefail

group_keys=()

echo "steps:"
for conf in services/*/service.conf; do
  svc="$(basename "$(dirname "$conf")")"
  SHARDS=1
  QUEUE=linux-small
  # shellcheck disable=SC1090
  source "$conf"
  group_keys+=("\"group-${svc}\"")

  cat <<YAML
  - group: ":package: ${svc}"
    key: "group-${svc}"
    steps:
      - label: "${svc}: test (shard %n of %t)"
        key: "test-${svc}"
        parallelism: ${SHARDS}
        agents: { queue: "${QUEUE}" }
        command: "bash .buildkite/scripts/work.sh service-test ${svc}"
      - label: "${svc}: build"
        key: "build-${svc}"
        depends_on: "test-${svc}"
        agents: { queue: "${QUEUE}" }
        command: "bash .buildkite/scripts/work.sh service-build ${svc}"
YAML
done

keys="$(IFS=,; echo "${group_keys[*]}")"
cat <<YAML
  - label: ":thinking_face: Decide what to deploy"
    depends_on: [${keys}]
    agents: { queue: "linux-small" }
    command: "bash .buildkite/scripts/work.sh decide"
YAML

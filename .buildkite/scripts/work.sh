#!/usr/bin/env bash
# Stand-in "work" for the Buildkite demo pipelines. Each action simulates
# a real CI task (tests, builds, deploys) so the pipelines run in seconds.
set -euo pipefail

action="${1:?usage: work.sh <action> [args]}"
shift

shard="${BUILDKITE_PARALLEL_JOB:-0}"
shards="${BUILDKITE_PARALLEL_JOB_COUNT:-1}"
retry="${BUILDKITE_RETRY_COUNT:-0}"

annotate() { # annotate <style> <context> <markdown>
  if command -v buildkite-agent >/dev/null; then
    buildkite-agent annotate --style "$1" --context "$2" "$3"
  else
    echo "[annotate:$1:$2] $3"
  fi
}

case "$action" in
  unit)
    echo "--- Running unit tests, shard $((shard + 1)) of $shards (attempt $((retry + 1)))"
    if [[ "$shard" == "2" && "$retry" == "0" ]]; then
      echo "^^^ +++"
      echo "Simulated flaky test failure. Exiting 75 so Buildkite retries automatically."
      exit 75
    fi
    sleep 3
    count=$(( (shard + 1) * 37 ))
    mkdir -p reports
    echo "shard $((shard + 1)): $count tests passed" > "reports/unit-$shard.txt"
    echo "$count tests passed"
    ;;

  e2e)
    browser="${1:?browser}"; viewport="${2:?viewport}"
    echo "--- E2E suite on $browser ($viewport)"
    sleep 2
    if [[ "$browser" == "webkit" && "$viewport" == "mobile" ]]; then
      echo "Known issue on WebKit mobile. This step is soft_fail, so the build stays green."
      exit 1
    fi
    echo "All E2E checks passed on $browser ($viewport)"
    ;;

  macos)
    echo "--- macOS smoke test"
    uname -a
    sw_vers || true
    ;;

  summary)
    echo "--- Collecting shard reports"
    buildkite-agent artifact download "reports/*.txt" .
    total=0
    lines=""
    for f in reports/*.txt; do
      n="$(awk '{print $3}' "$f")"
      total=$((total + n))
      lines+="- $(cat "$f")"$'\n'
    done
    echo "$lines"
    annotate success summary "### :white_check_mark: ${total} unit tests passed across all shards
${lines}
Shard 3 failed once on purpose and passed on its automatic retry. WebKit mobile is marked soft fail."
    ;;

  build-site)
    echo "--- Building site"
    mkdir -p dist
    cp index.html dist/
    echo "build ${BUILDKITE_BUILD_NUMBER:-local} commit ${BUILDKITE_COMMIT:-local}" > dist/version.txt
    tar czf site.tgz dist
    ls -la dist
    ;;

  deploy)
    env_name="${1:?environment}"
    echo "--- Fetching the artifact built earlier in this build"
    buildkite-agent artifact download site.tgz .
    tar xzf site.tgz
    cat dist/version.txt
    rollout="full"
    ticket="none"
    if [[ "$env_name" == "production" ]]; then
      rollout="$(buildkite-agent meta-data get rollout --default full)"
      ticket="$(buildkite-agent meta-data get ticket --default none)"
    fi
    echo "--- Deploying to $env_name (rollout: $rollout, ticket: $ticket)"
    if [[ "$rollout" == "canary" ]]; then
      for pct in 10 50 100; do echo "Canary at ${pct}%"; sleep 2; done
    else
      sleep 3
    fi
    annotate info "deploy-$env_name" ":rocket: Deployed **$(cat dist/version.txt)** to **$env_name** (rollout: $rollout, ticket: $ticket)"
    ;;

  changed)
    echo "--- Files changed since the previous commit"
    git diff --name-only HEAD~1 | tee changed.txt
    annotate info changed "**Changed in this commit:**
\`\`\`
$(cat changed.txt)
\`\`\`
Only the services whose folders changed were added to this build."
    ;;

  service-test)
    svc="${1:?service}"
    echo "--- Testing $svc, shard $((shard + 1)) of $shards"
    sleep 2
    echo "$svc tests passed"
    ;;

  service-build)
    svc="${1:?service}"
    echo "--- Building $svc"
    sleep 2
    echo "$svc built"
    ;;

  decide)
    msg="${BUILDKITE_MESSAGE:-}"
    if [[ "$msg" == *"[skip deploy]"* ]]; then
      annotate warning decide "Commit message has **[skip deploy]**, so no deploy steps were added."
      exit 0
    fi
    echo "--- Adding a deploy step per service at runtime"
    {
      echo "steps:"
      for conf in services/*/service.conf; do
        svc="$(basename "$(dirname "$conf")")"
        cat <<YAML
  - label: ":rocket: deploy ${svc}"
    agents: { queue: "linux-small" }
    concurrency: 1
    concurrency_group: "cicd-playground/deploy-${svc}"
    command: "echo Deploying ${svc} && sleep 2"
YAML
      done
    } | tee deploy-steps.yml
    buildkite-agent pipeline upload deploy-steps.yml
    annotate success decide "Tests passed, so this step uploaded deploy steps while the build was running."
    ;;

  *)
    echo "Unknown action: $action" >&2
    exit 2
    ;;
esac

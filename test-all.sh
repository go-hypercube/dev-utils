#!/usr/bin/env bash
# Run make test in every module, using the local integration-test services.
# Use dedicated databases: core tests refuse pre-existing framework history tables.
set -euo pipefail

workspace=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
for command in go make tee npm; do
    command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done

export POSTGRES_DSN='postgres://hypercube:localtest@127.0.0.1:15432/hypercube_test?sslmode=disable'
export MYSQL_DSN='hypercube:localtest@tcp(127.0.0.1:13306)/hypercube_test?parseTime=true&loc=UTC'
export REDIS_ADDR='127.0.0.1:16379'
export VALKEY_ADDR='127.0.0.1:16380'
export BROADCAST_TEST_REDIS_ADDR='127.0.0.1:16379'
export BROADCAST_TEST_VALKEY_ADDR='127.0.0.1:16380'
export BROADCAST_TEST_NATS_URL='nats://127.0.0.1:14222'
export RABBITMQ_URL='amqp://guest:guest@127.0.0.1:15673/'
export SQS_ENDPOINT='http://localhost:9324'
export S3_TEST_ENDPOINT='http://127.0.0.1:19000'
export AWS_ACCESS_KEY_ID='HYPERCUBE'
export AWS_SECRET_ACCESS_KEY='localtest-secret'
export AWS_SESSION_TOKEN=''
export AWS_REGION='us-east-1'
# make test invokes go test; Go reads these flags from its environment.
export GOFLAGS="${GOFLAGS:+$GOFLAGS }-mod=readonly -race -count=1 -timeout=5m -v"

modules=(
    go-hypercube hypercube-mail hypercube-sms hypercube-notification hypercube-auth hypercube-authorization
    hypercube-broadcast hypercube-broadcast-memory hypercube-broadcast-redis
    hypercube-broadcast-valkey hypercube-broadcast-nats
    hypercube-cache-memory hypercube-cache-redis hypercube-cache-valkey hypercube-cache-sql
    hypercube-queue-memory hypercube-queue-redis hypercube-queue-valkey hypercube-queue-sql
    hypercube-queue-rabbitmq hypercube-queue-sqs
    hypercube-ratelimiter-memory hypercube-ratelimiter-redis
    hypercube-ratelimiter-valkey hypercube-ratelimiter-sql
    hypercube-storage-local hypercube-storage-s3
    hypercube-broadcast/examples/authenticated
    cli
)
logs=$(mktemp -d "${TMPDIR:-/tmp}/hypercube-tests.XXXXXX")
passed=() failed=() skipped=()
echo "Test logs: $logs"

for module in "${modules[@]}"; do
    printf '\n=== %s ===\n' "$module"
    if [[ "$module" == cli ]]; then
        if ! packages=$(cd "$workspace/$module" && GOFLAGS= go list ./... 2>"$logs/cli-discovery.log"); then
            cat "$logs/cli-discovery.log" >&2
            failed+=("$module")
            continue
        fi
        if [[ -z "$packages" ]]; then
            echo 'SKIP: CLI scaffold has no Go packages yet.'
            skipped+=("$module")
            continue
        fi
    fi
    # pipefail retains a failing make exit status while tee records full output.
    if (cd "$workspace/$module" && make test) 2>&1 | tee "$logs/${module//\//_}.log"; then
        passed+=("$module")
    else
        failed+=("$module")
    fi
done

# Client commands retain independent logs and results; service/browser failures
# are required failures, never optional skips.
for task in install unit browser; do
    case "$task" in
        install) command=(npm ci) ;;
        unit) command=(npm test) ;;
        browser) command=(npm run test:browser:acceptance) ;;
    esac
    if (cd "$workspace/hypercube-broadcast/examples/authenticated/clients" && "${command[@]}") 2>&1 | tee "$logs/broadcast-client-$task.log"; then
        passed+=("broadcast-client-$task")
    else
        failed+=("broadcast-client-$task")
    fi
done

# Explicit WebSocket statuses keep transport acceptance visible alongside the
# full module suites above. These are required checks, not optional discovery.
for task in gateway distributed; do
    if [[ "$task" == gateway ]]; then
        module=hypercube-broadcast
        command=(go test -mod=readonly -race -count=1 -timeout=5m ./websocket)
    else
        module=hypercube-broadcast/examples/authenticated
        command=(go test -mod=readonly -race -count=1 -timeout=5m -run 'TestWebSocketCrossProcessAndMixedRealBackends|TestWebSocketLostReplyReconnectsAcrossLoadBalancerWithoutReplay' ./integration)
    fi
    if (cd "$workspace/$module" && "${command[@]}") 2>&1 | tee "$logs/websocket-$task.log"; then
        passed+=("websocket-$task")
    else
        failed+=("websocket-$task")
    fi
done

printf '\nPassed: %d | Failed: %d | Skipped: %d\n' "${#passed[@]}" "${#failed[@]}" "${#skipped[@]}"
if (( ${#skipped[@]} )); then printf 'Skipped: %s\n' "${skipped[*]}"; fi
if (( ${#failed[@]} )); then printf 'Failed: %s\n' "${failed[*]}"; fi
echo "Full logs: $logs"
(( ${#failed[@]} == 0 ))

#!/usr/bin/env bash
# Start or reuse the eight local integration-test services. Containers remain running.
set -euo pipefail

for command in docker curl timeout; do
    command -v "$command" >/dev/null || { echo "Required command not found: $command" >&2; exit 1; }
done
docker info >/dev/null

# check_port refuses to reuse a container with an unexpected published address.
check_port() {
    local name=$1 host_port=$2 container_port=$3 mapping
    mapping=$(docker port "$name" "$container_port/tcp")
    if [[ "$mapping" != "127.0.0.1:$host_port" ]]; then
        echo "$name has port mapping '$mapping'; expected 127.0.0.1:$host_port." >&2
        return 1
    fi
}

# start_service accepts Docker options, then optional -- and container arguments.
start_service() {
    local name=$1 image=$2 host_port=$3 container_port=$4
    shift 4
    local -a docker_options=() container_command=()
    while (( $# )); do
        if [[ $1 == -- ]]; then
            shift
            container_command=("$@")
            break
        fi
        docker_options+=("$1")
        shift
    done
    local existing_image
    if existing_image=$(docker container inspect --format '{{.Config.Image}}' "$name" 2>/dev/null); then
        if [[ "$existing_image" != "$image" ]]; then
            echo "$name uses $existing_image, expected $image; refusing to replace it." >&2
            return 1
        fi
        if [[ $(docker container inspect --format '{{.State.Running}}' "$name") != true ]]; then
            docker start "$name" >/dev/null
        fi
        echo "Reusing $name"
    else
        docker run -d --rm --name "$name" \
            -p "127.0.0.1:$host_port:$container_port" \
            "${docker_options[@]}" "$image" "${container_command[@]}" >/dev/null
        echo "Started $name"
    fi
    check_port "$name" "$host_port" "$container_port"
}

# wait_for_service bounds both individual probes and total startup time.
wait_for_service() {
    local name=$1 deadline=$((SECONDS + 120))
    shift
    echo "Waiting for $name..."
    until timeout 5s "$@" >/dev/null 2>&1; do
        if (( SECONDS >= deadline )); then
            echo "$name did not become ready within 120 seconds." >&2
            echo "Inspect it with: docker logs $name" >&2
            return 1
        fi
        sleep 2
    done
    echo "$name is ready"
}

start_service hypercube-pg postgres:18 15432 5432 \
    -e POSTGRES_DB=hypercube_test -e POSTGRES_USER=hypercube -e POSTGRES_PASSWORD=localtest
start_service hypercube-mysql mysql:8.4 13306 3306 \
    -e MYSQL_DATABASE=hypercube_test -e MYSQL_USER=hypercube \
    -e MYSQL_PASSWORD=localtest -e MYSQL_RANDOM_ROOT_PASSWORD=yes
start_service hypercube-redis redis:8 16379 6379
start_service hypercube-valkey valkey/valkey:9.2 16380 6379
start_service hypercube-nats nats:2.15.3 14222 4222 \
    -p 127.0.0.1:18222:8222 \
    -- -m 8222
check_port hypercube-nats 18222 8222
start_service hypercube-rabbitmq rabbitmq:4 15673 5672
start_service hypercube-sqs softwaremill/elasticmq-native:1.7.1 9324 9324
start_service hypercube-s3 rustfs/rustfs:latest 19000 9000 \
    -p 127.0.0.1:19001:9001 \
    -v hypercube-s3-data:/data \
    -e RUSTFS_ACCESS_KEY=HYPERCUBE \
    -e RUSTFS_SECRET_KEY=localtest-secret \
    -e RUSTFS_ADDRESS=:9000 \
    -e RUSTFS_CONSOLE_ADDRESS=:9001 \
    -e RUSTFS_CONSOLE_ENABLE=true \
    -- /data
check_port hypercube-s3 19001 9001

wait_for_service hypercube-pg docker exec hypercube-pg \
    pg_isready -h 127.0.0.1 -U hypercube -d hypercube_test
wait_for_service hypercube-mysql docker exec hypercube-mysql \
    mysql --host=127.0.0.1 --connect-timeout=3 --user=hypercube \
    --password=localtest --database=hypercube_test --execute='SELECT 1'
wait_for_service hypercube-redis docker exec hypercube-redis redis-cli ping
wait_for_service hypercube-valkey docker exec hypercube-valkey valkey-cli ping
wait_for_service hypercube-nats curl --fail --silent --show-error --max-time 3 \
    'http://127.0.0.1:18222/healthz'
wait_for_service hypercube-rabbitmq docker exec hypercube-rabbitmq rabbitmq-diagnostics -q check_running
wait_for_service hypercube-sqs curl --fail --silent --show-error --max-time 3 \
    'http://localhost:9324/?Action=ListQueues&Version=2012-11-05'
wait_for_service hypercube-s3 curl --fail --silent --show-error --max-time 3 \
    'http://127.0.0.1:19000/health/ready'

echo 'S3 endpoint: http://127.0.0.1:19000 | Console: http://127.0.0.1:19001'
echo 'S3 test access key: HYPERCUBE | Secret key: localtest-secret'
echo 'All eight services are ready. Run ./test-all.sh next.'

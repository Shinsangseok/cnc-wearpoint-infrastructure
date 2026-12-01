#!/usr/bin/env bash
set -euo pipefail

POD_NAME="cnc-wearpoint-pod"
NETWORK_NAME="cnc-wearpoint"
SUBNET="172.31.0.0/24"
GATEWAY="172.31.0.1"

if [[ "$(id -u)" -ne 0 ]]; then
    echo "Rootful Podman 환경에서 실행하세요."
    exit 1
fi

# 기존 리소스 보호
if podman pod exists "$POD_NAME"; then
    echo "ERROR: 기존 Pod가 존재합니다."
    exit 1
fi

if podman network exists "$NETWORK_NAME"; then
    echo "ERROR: 기존 Network가 존재합니다."
    exit 1
fi

for volume in mysql_data data-app data-mlflow; do
    if podman volume exists "$volume"; then
        echo "ERROR: 기존 Volume이 존재합니다: $volume"
        exit 1
    fi
done

# Network
podman network create \
    --driver bridge \
    --subnet "$SUBNET" \
    --gateway "$GATEWAY" \
    "$NETWORK_NAME"

# Persistent Volumes
podman volume create mysql_data
podman volume create data-app
podman volume create data-mlflow

# Pod
podman pod create \
    --name "$POD_NAME" \
    --network "$NETWORK_NAME" \
    -p 127.0.0.1:3306:3306 \
    -p 127.0.0.1:5000:5000 \
    -p 127.0.0.1:8443:443

echo "Pod infrastructure creation: PASS"

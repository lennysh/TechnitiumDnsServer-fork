#!/bin/bash

# Build script for the .NET SDK container image used for building apps
# This script ONLY builds the container image from the Containerfile
#
# Usage: ./build-container.sh [APP_NAME]
#   APP_NAME is used to generate a unique image name/tag

set -e

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Get app name from parameter (optional, used for image naming)
APP_NAME="${1:-app}"
IMAGE_NAME="${APP_NAME,,}:build"
IMAGE_NAME="${IMAGE_NAME// /-}"

# Detect container runtime (Docker or Podman)
CONTAINER_CMD=""
if command -v podman &> /dev/null; then
    CONTAINER_CMD="podman"
    echo "Using Podman"
elif command -v docker &> /dev/null; then
    CONTAINER_CMD="docker"
    echo "Using Docker"
else
    echo "Error: Neither Docker nor Podman is installed or in PATH"
    echo "Please install one of:"
    echo "  - Docker from https://docs.docker.com/get-docker/"
    echo "  - Podman from https://podman.io/getting-started/installation"
    exit 1
fi

# Build the container image from Containerfile
echo "Building container image: ${IMAGE_NAME}..."
cd "${SCRIPT_DIR}"

${CONTAINER_CMD} build \
    -f "${SCRIPT_DIR}/Containerfile" \
    -t "${IMAGE_NAME}" \
    "${SCRIPT_DIR}"

if [ $? -eq 0 ]; then
    echo "✓ Container image built successfully: ${IMAGE_NAME}"
else
    echo "✗ Container build failed!"
    exit 1
fi

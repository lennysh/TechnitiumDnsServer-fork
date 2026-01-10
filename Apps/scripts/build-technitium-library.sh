#!/bin/bash

# Build script for all TechnitiumLibrary DLLs
# Builds all required TechnitiumLibrary components using either local .NET SDK or containers
#
# Usage: ./build-technitium-library.sh

set -e

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DNS_SERVER_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
TECHNITIUM_LIB_DIR="${DNS_SERVER_ROOT}/../TechnitiumLibrary"

# Check if TechnitiumLibrary directory exists
if [ ! -d "${TECHNITIUM_LIB_DIR}" ]; then
    echo "Error: TechnitiumLibrary directory not found at: ${TECHNITIUM_LIB_DIR}"
    echo ""
    echo "Please ensure TechnitiumLibrary is cloned to the expected location:"
    echo "  ${TECHNITIUM_LIB_DIR}"
    echo ""
    echo "Or clone it:"
    echo "  cd $(dirname "${TECHNITIUM_LIB_DIR}")"
    echo "  git clone https://github.com/TechnitiumSoftware/TechnitiumLibrary.git"
    exit 1
fi

echo "Building TechnitiumLibrary DLLs..."
echo "Location: ${TECHNITIUM_LIB_DIR}"
echo ""

# Check if dotnet is available, otherwise use Docker
if command -v dotnet &> /dev/null; then
    USE_DOCKER=false
    echo "Using local .NET SDK"
else
    USE_DOCKER=true
    echo ".NET SDK not found, using container runtime instead"
    
    # Check for Docker or Podman
    if ! command -v docker &> /dev/null && ! command -v podman &> /dev/null; then
        echo "Error: Neither .NET SDK nor container runtime (Docker/Podman) is available"
        echo "Please install one of:"
        echo "  - .NET 9.0 SDK from https://dotnet.microsoft.com/download"
        echo "  - Docker from https://docs.docker.com/get-docker/"
        echo "  - Podman from https://podman.io/getting-started/installation"
        exit 1
    fi
fi

# Detect container runtime if using Docker
if [ "$USE_DOCKER" = true ]; then
    if command -v podman &> /dev/null; then
        CONTAINER_CMD="podman"
        VOLUME_OPTS="rw,z"
        echo "Using Podman"
    else
        CONTAINER_CMD="docker"
        VOLUME_OPTS="rw"
        echo "Using Docker"
    fi
fi

# List of projects to build (in dependency order)
# Core libraries first, then dependent libraries
PROJECTS=(
    "TechnitiumLibrary/TechnitiumLibrary.csproj"
    "TechnitiumLibrary.ByteTree/TechnitiumLibrary.ByteTree.csproj"
    "TechnitiumLibrary.IO/TechnitiumLibrary.IO.csproj"
    "TechnitiumLibrary.Net/TechnitiumLibrary.Net.csproj"
    "TechnitiumLibrary.Net.Mail/TechnitiumLibrary.Net.Mail.csproj"
    "TechnitiumLibrary.Net.BitTorrent/TechnitiumLibrary.Net.BitTorrent.csproj"
    "TechnitiumLibrary.Net.Firewall/TechnitiumLibrary.Net.Firewall.csproj"
    "TechnitiumLibrary.Net.Tor/TechnitiumLibrary.Net.Tor.csproj"
    "TechnitiumLibrary.Net.UPnP/TechnitiumLibrary.Net.UPnP.csproj"
    "TechnitiumLibrary.Security.Cryptography/TechnitiumLibrary.Security.Cryptography.csproj"
    "TechnitiumLibrary.Security.OTP/TechnitiumLibrary.Security.OTP.csproj"
)

# Build each project
cd "${TECHNITIUM_LIB_DIR}"

# Check if timeout command is available
HAS_TIMEOUT=false
if command -v timeout &> /dev/null; then
    HAS_TIMEOUT=true
    echo "Using timeout command (10 minute limit per project)"
else
    echo "Warning: timeout command not available, builds may hang on network issues"
fi

# Function to build a project with retry logic (only retries on timeouts)
build_project() {
    local project="$1"
    local project_name="$2"
    local max_retries=3
    local retry_count=0
    
    while [ $retry_count -lt $max_retries ]; do
        local build_success=false
        local exit_code=0
        local is_timeout=false
        
        if [ "$USE_DOCKER" = true ]; then
            # Build using container with increased NuGet timeout
            # Set NUGET_REQUEST_TIMEOUT to 300 seconds (5 minutes)
            if [ "$HAS_TIMEOUT" = true ]; then
                if timeout 600 ${CONTAINER_CMD} run --rm \
                    -e NUGET_REQUEST_TIMEOUT=300000 \
                    -v "${TECHNITIUM_LIB_DIR}:/workspace:${VOLUME_OPTS}" \
                    mcr.microsoft.com/dotnet/sdk:9.0 \
                    sh -c "cd /workspace && dotnet build ${project} -c Release --no-incremental"; then
                    build_success=true
                else
                    exit_code=$?
                    # Exit code 124 means timeout command killed the process
                    if [ $exit_code -eq 124 ]; then
                        is_timeout=true
                    fi
                fi
            else
                if ${CONTAINER_CMD} run --rm \
                    -e NUGET_REQUEST_TIMEOUT=300000 \
                    -v "${TECHNITIUM_LIB_DIR}:/workspace:${VOLUME_OPTS}" \
                    mcr.microsoft.com/dotnet/sdk:9.0 \
                    sh -c "cd /workspace && dotnet build ${project} -c Release --no-incremental"; then
                    build_success=true
                else
                    exit_code=$?
                fi
            fi
        else
            # Build using local dotnet with increased NuGet timeout
            export NUGET_REQUEST_TIMEOUT=300000
            if [ "$HAS_TIMEOUT" = true ]; then
                if timeout 600 dotnet build "${project}" -c Release --no-incremental; then
                    build_success=true
                else
                    exit_code=$?
                    # Exit code 124 means timeout command killed the process
                    if [ $exit_code -eq 124 ]; then
                        is_timeout=true
                    fi
                fi
            else
                if dotnet build "${project}" -c Release --no-incremental; then
                    build_success=true
                else
                    exit_code=$?
                fi
            fi
        fi
        
        if [ "$build_success" = true ]; then
            return 0
        fi
        
        # Only retry on timeouts, not on other failures
        if [ "$is_timeout" = true ]; then
            echo "  Build timed out after 10 minutes"
            retry_count=$((retry_count + 1))
            if [ $retry_count -lt $max_retries ]; then
                echo "  Retrying build (attempt $((retry_count + 1))/$max_retries)..."
                sleep 5
            fi
        else
            echo "  Build failed (exit code: $exit_code)"
            return 1
        fi
    done
    
    return 1
}

for project in "${PROJECTS[@]}"; do
    if [ ! -f "${project}" ]; then
        echo "⚠ Warning: Project file not found: ${project}"
        continue
    fi
    
    project_name=$(basename "${project}" .csproj)
    echo ""
    echo "Building ${project_name}..."
    
    if build_project "${project}" "${project_name}"; then
        echo "✓ ${project_name} built successfully"
    else
        echo "✗ ${project_name} build failed after 3 attempts!"
        exit 1
    fi
done

echo ""
echo "✓ All TechnitiumLibrary DLLs built successfully!"
echo ""
echo "Built DLLs are located at:"
echo "  ${TECHNITIUM_LIB_DIR}/bin/"
echo ""
ls -lh "${TECHNITIUM_LIB_DIR}/bin/"*.dll 2>/dev/null | awk '{print "  " $9 " (" $5 ")"}' || echo "  (No DLLs found)"


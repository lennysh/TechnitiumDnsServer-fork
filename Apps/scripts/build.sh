#!/bin/bash

# Generic build script for Technitium DNS Server Apps
# Builds any app into a DLL that can be used by Technitium DNS Server
# Uses Docker if dotnet is not available locally
#
# Usage: ./build.sh [APP_NAME]
#   If APP_NAME is not provided, a list of available apps will be shown

set -e

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APPS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
DNS_SERVER_ROOT="$(cd "${APPS_DIR}/.." && pwd)"

# Function to list available apps
list_available_apps() {
    echo "Available apps:"
    echo ""
    for app_dir in "${APPS_DIR}"/*/; do
        if [ -d "${app_dir}" ] && [ -f "${app_dir}"*.csproj ]; then
            app_name=$(basename "${app_dir}")
            echo "  - ${app_name}"
        fi
    done
    echo ""
    echo "Usage: $0 <APP_NAME>"
    echo "Example: $0 BlockedServicesApp"
}

# Get app name from parameter or show list
if [ -z "$1" ]; then
    echo "No app name provided."
    echo ""
    list_available_apps
    exit 1
fi

APP_NAME="$1"
APP_DIR="${APPS_DIR}/${APP_NAME}"

# Validate app directory exists
if [ ! -d "${APP_DIR}" ]; then
    echo "Error: App directory not found: ${APP_DIR}"
    echo ""
    list_available_apps
    exit 1
fi

# Check for .csproj file
CSPROJ_FILE="${APP_DIR}/${APP_NAME}.csproj"
if [ ! -f "${CSPROJ_FILE}" ]; then
    echo "Error: ${APP_NAME}.csproj not found at ${CSPROJ_FILE}"
    exit 1
fi

echo "Building ${APP_NAME}..."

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

# Check if we're in the right location (should have DnsServerCore.ApplicationCommon nearby)
if [ ! -d "${DNS_SERVER_ROOT}/DnsServerCore.ApplicationCommon" ]; then
    echo "Error: DnsServerCore.ApplicationCommon not found"
    echo "Please run this script from within the Technitium DNS Server repository"
    echo "Expected structure: Apps/scripts/build.sh"
    exit 1
fi

# Check if TechnitiumLibrary is built
TECHNITIUM_LIB_DIR="${DNS_SERVER_ROOT}/../TechnitiumLibrary"
if [ ! -f "${TECHNITIUM_LIB_DIR}/bin/TechnitiumLibrary.dll" ]; then
    echo "Warning: TechnitiumLibrary.dll not found at expected location"
    echo "Expected: ${TECHNITIUM_LIB_DIR}/bin/TechnitiumLibrary.dll"
    echo ""
    echo "You may need to build TechnitiumLibrary first:"
    echo "  cd ${TECHNITIUM_LIB_DIR}"
    echo "  dotnet build TechnitiumLibrary/TechnitiumLibrary.csproj -c Release"
    echo "  dotnet build TechnitiumLibrary.Net/TechnitiumLibrary.Net.csproj -c Release"
    echo ""
    read -p "Continue anyway? (y/n) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        exit 1
    fi
fi

# Check if Mail DLL needs to be built (for apps that use SMTP)
if [ ! -f "${TECHNITIUM_LIB_DIR}/bin/TechnitiumLibrary.Net.Mail.dll" ] && [ -f "${TECHNITIUM_LIB_DIR}/TechnitiumLibrary.Net.Mail/TechnitiumLibrary.Net.Mail.csproj" ]; then
    echo "TechnitiumLibrary.Net.Mail.dll not found, building it..."
    if [ "$USE_DOCKER" = true ]; then
        # Build using container
        echo "Building Mail DLL using container..."
        # Detect container runtime
        if command -v podman &> /dev/null; then
            CONTAINER_CMD="podman"
            VOLUME_OPTS="rw,z"
        else
            CONTAINER_CMD="docker"
            VOLUME_OPTS="rw"
        fi
        
        ${CONTAINER_CMD} run --rm \
            -v "${TECHNITIUM_LIB_DIR}:/workspace:${VOLUME_OPTS}" \
            mcr.microsoft.com/dotnet/sdk:9.0 \
            sh -c "cd /workspace && dotnet build TechnitiumLibrary.Net.Mail/TechnitiumLibrary.Net.Mail.csproj -c Release"
        
        if [ -f "${TECHNITIUM_LIB_DIR}/bin/TechnitiumLibrary.Net.Mail.dll" ]; then
            echo "✓ TechnitiumLibrary.Net.Mail built successfully"
        else
            echo "⚠ Warning: Failed to build TechnitiumLibrary.Net.Mail"
            echo "  The app build will continue, but SMTP features will not work without this DLL"
        fi
    else
        # Build using local dotnet
        echo "Building Mail DLL using local .NET SDK..."
        cd "${TECHNITIUM_LIB_DIR}"
        dotnet build TechnitiumLibrary.Net.Mail/TechnitiumLibrary.Net.Mail.csproj -c Release
        if [ -f "${TECHNITIUM_LIB_DIR}/bin/TechnitiumLibrary.Net.Mail.dll" ]; then
            echo "✓ TechnitiumLibrary.Net.Mail built successfully"
        else
            echo "⚠ Warning: Failed to build TechnitiumLibrary.Net.Mail"
        fi
    fi
fi

# Build the app
if [ "$USE_DOCKER" = true ]; then
    # Build using container
    echo "Building using container..."
    
    # Detect container runtime
    if command -v podman &> /dev/null; then
        CONTAINER_CMD="podman"
        VOLUME_OPTS_RO="ro,z"
        VOLUME_OPTS_RW="rw,z"
    else
        CONTAINER_CMD="docker"
        VOLUME_OPTS_RO="ro"
        VOLUME_OPTS_RW="rw"
    fi
    
    # Build container image first
    echo "Building container image..."
    "${SCRIPT_DIR}/build-container.sh" "${APP_NAME}"
    
    IMAGE_NAME="${APP_NAME,,}:build"
    IMAGE_NAME="${IMAGE_NAME// /-}"
    
    # Prepare volume mounts
    VOLUME_ARGS=()
    if [ -f "${TECHNITIUM_LIB_DIR}/bin/TechnitiumLibrary.dll" ]; then
        VOLUME_ARGS+=(-v "${TECHNITIUM_LIB_DIR}/bin:/libs/TechnitiumLibrary/bin:${VOLUME_OPTS_RO}")
    fi
    
    # Create output directory
    mkdir -p "${APP_DIR}/bin"
    
    # Run the container to build the app
    echo "Building app in container..."
    ${CONTAINER_CMD} run --rm \
        -v "${APP_DIR}:/app:${VOLUME_OPTS_RO}" \
        -v "${DNS_SERVER_ROOT}/DnsServerCore.ApplicationCommon:/workspace/DnsServerCore.ApplicationCommon:${VOLUME_OPTS_RO}" \
        -v "${APP_DIR}/bin:/output:${VOLUME_OPTS_RW}" \
        "${VOLUME_ARGS[@]}" \
        "${IMAGE_NAME}" \
        sh -c "
            set -e && \
            cd /build && \
            # Copy app files
            cp -r /app/. . && \
            # Copy ApplicationCommon to correct relative path
            mkdir -p ../DnsServerCore.ApplicationCommon && \
            cp -r /workspace/DnsServerCore.ApplicationCommon/. ../DnsServerCore.ApplicationCommon/ && \
            # Copy TechnitiumLibrary DLLs if available
            if [ -d /libs/TechnitiumLibrary/bin ]; then \
                mkdir -p ../TechnitiumLibrary/bin && \
                cp /libs/TechnitiumLibrary/bin/*.dll ../TechnitiumLibrary/bin/ 2>/dev/null || true && \
                cp /libs/TechnitiumLibrary/bin/*.deps.json ../TechnitiumLibrary/bin/ 2>/dev/null || true; \
            fi && \
            # Build the app
            dotnet build ${APP_NAME}.csproj -c Release && \
            # Copy output to mounted volume
            mkdir -p /output/Release && \
            cp -r bin/Release/. /output/Release/
        "
    BUILD_EXIT_CODE=$?
else
    # Use local dotnet
    echo "Building ${APP_NAME}..."
    cd "${APP_DIR}"
    dotnet build "${APP_NAME}.csproj" -c Release
    BUILD_EXIT_CODE=$?
fi

# Check if build was successful
if [ $BUILD_EXIT_CODE -eq 0 ]; then
    echo ""
    echo "✓ Build successful!"
    echo ""
    echo "The DLL should be located at:"
    echo "  ${APP_DIR}/bin/Release/${APP_NAME}.dll"
    echo ""
    if [ -f "${APP_DIR}/bin/Release/${APP_NAME}.dll" ]; then
        echo "✓ DLL file confirmed at expected location"
    fi
    echo ""
    echo "To use this app:"
    echo "  1. Copy the entire ${APP_NAME} folder to your Technitium DNS Server's apps directory"
    echo "  2. Ensure the DLL is in the app folder (or let Technitium build it)"
    echo "  3. Configure dnsApp.config with your desired settings"
else
    echo ""
    echo "✗ Build failed!"
    exit 1
fi


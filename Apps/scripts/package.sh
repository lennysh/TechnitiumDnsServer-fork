#!/bin/bash

# Generic package script for Technitium DNS Server Apps
# Creates a ZIP file with all necessary files for installation
#
# Usage: ./package.sh [APP_NAME]
#   If APP_NAME is not provided, a list of available apps will be shown

set -e

# Get the directory where this script is located
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APPS_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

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
ZIP_NAME="${APP_NAME}.zip"
TEMP_DIR=$(mktemp -d)

# Validate app directory exists
if [ ! -d "${APP_DIR}" ]; then
    echo "Error: App directory not found: ${APP_DIR}"
    echo ""
    list_available_apps
    exit 1
fi

# Clean up on exit
trap "rm -rf $TEMP_DIR" EXIT

echo "Packaging ${APP_NAME}..."

# Check if Release directory exists
if [ ! -d "${APP_DIR}/bin/Release" ]; then
    echo "Error: Release directory not found at ${APP_DIR}/bin/Release"
    echo "  Run ./build.sh ${APP_NAME} or ./build-container.sh ${APP_NAME} first to build the app"
    exit 1
fi

# Copy only Release contents to temp directory
echo "Copying Release contents..."
cp -r "${APP_DIR}/bin/Release"/* "${TEMP_DIR}/" 2>/dev/null || true

# Verify DLL exists
if [ ! -f "${TEMP_DIR}/${APP_NAME}.dll" ]; then
    echo "Error: ${APP_NAME}.dll not found in Release directory"
    exit 1
fi

RELEASE_FILES=$(ls -1 "${TEMP_DIR}" | wc -l)
echo "✓ Release contents copied (${RELEASE_FILES} files)"

# Remove old zip if it exists
if [ -f "${APP_DIR}/${ZIP_NAME}" ]; then
    echo "Removing old ${ZIP_NAME}..."
    rm "${APP_DIR}/${ZIP_NAME}"
fi

# Create the zip file from temp directory (files in root of ZIP)
echo "Creating ${ZIP_NAME}..."
cd "${TEMP_DIR}"
zip -r "${APP_DIR}/${ZIP_NAME}" . > /dev/null

# Get file size
ZIP_SIZE=$(du -h "${APP_DIR}/${ZIP_NAME}" | cut -f1)

echo ""
echo "✓ Successfully created ${ZIP_NAME} (${ZIP_SIZE})"
echo "  Location: ${APP_DIR}/${ZIP_NAME}"
echo ""
echo "To install:"
echo "  1. Extract ${ZIP_NAME} to your Technitium DNS Server's apps directory"
echo "  2. The app is pre-built and ready to use"
echo "  3. Configure dnsApp.config with your desired settings"
echo ""


# Technitium DNS Server App Build Scripts

This directory contains centralized build, package, and container scripts for all Technitium DNS Server apps.

## Available Scripts

### `build.sh`
Builds any app using either the local .NET SDK or Docker/Podman if .NET SDK is not available.

**Usage:**
```bash
./build.sh [APP_NAME]
```

**Examples:**
```bash
# Show list of available apps
./build.sh

# Build a specific app
./build.sh BlockedServicesApp
./build.sh AdvancedBlockingApp
```

### `build-container.sh`
Builds any app using Docker or Podman (automatically detects which is available). This is useful when you don't have the .NET SDK installed locally.

**Usage:**
```bash
./build-container.sh [APP_NAME]
```

**Examples:**
```bash
# Show list of available apps
./build-container.sh

# Build a specific app using containers
./build-container.sh BlockedServicesApp
```

### `package.sh`
Creates a ZIP file containing the built app files for easy distribution and installation.

**Usage:**
```bash
./package.sh [APP_NAME]
```

**Examples:**
```bash
# Show list of available apps
./package.sh

# Package a specific app
./package.sh BlockedServicesApp
```

**Note:** The app must be built first (using `build.sh` or `build-container.sh`) before packaging.

## Workflow

1. **Build the app:**
   ```bash
   ./build.sh BlockedServicesApp
   # or
   ./build-container.sh BlockedServicesApp
   ```

2. **Package the app:**
   ```bash
   ./package.sh BlockedServicesApp
   ```

3. **Install the app:**
   - Extract the generated `APP_NAME.zip` file to your Technitium DNS Server's apps directory
   - Configure `dnsApp.config` with your desired settings

## Requirements

- **For local builds:** .NET 9.0 SDK
- **For container builds:** Docker or Podman
- **For packaging:** `zip` command (usually pre-installed on Linux/macOS)

## How It Works

All scripts:
- Automatically discover available apps by scanning the `Apps/` directory
- Show a list of available apps if no app name is provided
- Validate that the app exists and has a `.csproj` file
- Use consistent paths and naming conventions

The scripts are designed to work from the `Apps/scripts/` directory and automatically detect the repository structure.


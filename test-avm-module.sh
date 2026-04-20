#!/bin/bash
set -e

# Script to test an AVM module
# Usage: bash test-avm.sh REPO_URL FOLDER_NAME [DOCKER_IMAGE]
# Example: bash test-avm.sh https://github.com/Azure/terraform-azurerm-avm-res-keyvault-vault.git terraform-azurerm-avm-res-keyvault-vault localrunner_avm
# If DOCKER_IMAGE is not provided, it defaults to localrunner_avm

# Check if required arguments are provided
if [ $# -lt 2 ]; then
    echo "Usage: $0 REPO_URL FOLDER_NAME [DOCKER_IMAGE]"
    exit 1
fi

REPO_URL="$1"
FOLDER_NAME="$2"
DOCKER_IMAGE="${3:-localrunner_avm}"  # Use third parameter if provided, otherwise default to localrunner_avm
TEMP_DIR="/tmp/${FOLDER_NAME}"

echo "===== Testing AVM module: $FOLDER_NAME ====="
echo "Using Docker image: $DOCKER_IMAGE"

# Remove existing directory if it exists
if [ -d "$TEMP_DIR" ]; then
    echo "Removing existing directory: $TEMP_DIR"
    rm -rf "$TEMP_DIR"
fi

# Clone repository
echo "Cloning $REPO_URL to $TEMP_DIR"
git clone "$REPO_URL" "$TEMP_DIR" || { echo "Failed to clone $REPO_URL"; exit 1; }

# The HashiCorp PGP signing subkey used to sign Terraform releases expired in
# April 2026.  tenv's auto-install mode cannot accept CLI flags, so the only
# clean fix is to pre-install Terraform once with `tenv tf install --skip-signature`
# into a Docker named volume and then mount that populated tenv root into the
# main container with TENV_AUTO_INSTALL=false.  tenv will find the binary
# already installed and proxy to it without repeating the PGP check.
TENV_VOLUME="tenv_preinstall_$$"
docker volume create --label "tenv-preinstall=1" "$TENV_VOLUME" > /dev/null
trap 'docker volume rm '"$TENV_VOLUME"' > /dev/null 2>&1 || true' EXIT

echo "Pre-installing Terraform via tenv (--skip-signature)..."
docker run --rm \
    -v "${TENV_VOLUME}:/home/runtimeuser/.tenv" \
    "$DOCKER_IMAGE" \
    tenv tf install --skip-signature

# Run pre-commit check
echo "Running pre-commit check"
docker run --rm \
    -v "$(pwd):/scaffold" \
    -e LOCAL_SCRIPT="/scaffold/avm_scripts" \
    -e MPTF_DIR="/scaffold/avm_mapotf" \
    -v "$TEMP_DIR:/src" \
    -v "${TENV_VOLUME}:/home/runtimeuser/.tenv" \
    -v "${HOME}/.azure:/home/runtimeuser/.azure" \
    -e TENV_AUTO_INSTALL=false \
    -w /src \
    "$DOCKER_IMAGE" \
    bash -c 'make pre-commit && git add -A && git commit -am "test" && make pr-check' \
    || { echo "pre-commit failed"; exit 1; }

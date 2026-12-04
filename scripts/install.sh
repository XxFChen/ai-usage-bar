#!/usr/bin/env bash
set -euo pipefail

REPO="XxFChen/ai-usage-bar"
APP_NAME="UsageBar.app"
ASSET_NAME="UsageBar-macOS-arm64.zip"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: AI Usage Bar currently supports macOS 14+ only." >&2
  exit 1
fi

INSTALL_DIR="/Applications"
if [[ ! -w "$INSTALL_DIR" ]]; then
  INSTALL_DIR="$HOME/Applications"
  mkdir -p "$INSTALL_DIR"
fi

TMP_DIR="$(mktemp -d)"
cleanup() { rm -rf "$TMP_DIR"; }
trap cleanup EXIT

INSTALLED=0
ARCH="$(uname -m)"

if [[ "$ARCH" == "arm64" ]]; then
  ZIP_URL="https://github.com/${REPO}/releases/latest/download/${ASSET_NAME}"
  echo "Downloading ${APP_NAME} (macOS arm64)..."
  if curl -fsSL "$ZIP_URL" -o "$TMP_DIR/$ASSET_NAME" 2>/dev/null; then
    ditto -xk "$TMP_DIR/$ASSET_NAME" "$TMP_DIR/extracted"
    if [[ -d "$TMP_DIR/extracted/$APP_NAME" ]]; then
      pkill -x UsageBar 2>/dev/null || true
      rm -rf "$INSTALL_DIR/$APP_NAME"
      cp -R "$TMP_DIR/extracted/$APP_NAME" "$INSTALL_DIR/$APP_NAME"
      INSTALLED=1
    fi
  fi
fi

if [[ "$INSTALLED" -ne 1 ]]; then
  echo "Building ${APP_NAME} locally from source..."
  if ! command -v swift >/dev/null 2>&1; then
    echo "Error: Swift toolchain not found. Install Xcode Command Line Tools with: xcode-select --install" >&2
    exit 1
  fi
  git clone --depth 1 "https://github.com/${REPO}.git" "$TMP_DIR/repo"
  "$TMP_DIR/repo/scripts/build-app.sh"
  pkill -x UsageBar 2>/dev/null || true
  rm -rf "$INSTALL_DIR/$APP_NAME"
  cp -R "$TMP_DIR/repo/dist/$APP_NAME" "$INSTALL_DIR/$APP_NAME"
fi

xattr -dr com.apple.quarantine "$INSTALL_DIR/$APP_NAME" 2>/dev/null || true
open "$INSTALL_DIR/$APP_NAME"

echo "Installed and launched: $INSTALL_DIR/$APP_NAME"

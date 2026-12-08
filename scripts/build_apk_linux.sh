#!/usr/bin/env bash
set -euo pipefail

# One-shot Linux x86_64 setup, analyze, test & release APK builder for BelloNime Flutter.
# Usage:
#   bash scripts/build_apk_linux.sh [--skip-setup] [--release v1.0.0]

API_BASE_URL="${API_BASE_URL:-https://bellonime-api.vercel.app}"
SDK_ROOT="${SDK_ROOT:-$HOME/sdk}"
FLUTTER_DIR="${FLUTTER_DIR:-$SDK_ROOT/flutter}"
ANDROID_DIR="${ANDROID_HOME:-$SDK_ROOT/android}"
CMDLINE_URL="https://dl.google.com/android/repository/commandlinetools-linux-11076708_latest.zip"

SKIP_SETUP=false
RELEASE_TAG=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --skip-setup)
      SKIP_SETUP=true
      shift
      ;;
    --release)
      RELEASE_TAG="${2:-}"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 1
      ;;
  esac
done

SUDO=""
if [[ "$(id -u)" -ne 0 ]] && command -v sudo >/dev/null 2>&1; then
  SUDO="sudo"
fi

if [[ "$SKIP_SETUP" == "false" ]]; then
  echo "==> [1/6] Checking system packages & JDK 17..."
  if command -v apt-get >/dev/null 2>&1; then
    MISSING_PKGS=()
    for cmd_pkg in "curl:curl" "git:git" "unzip:unzip" "xz:xz-utils" "zip:zip" "python3:python3"; do
      cmd="${cmd_pkg%%:*}"
      pkg="${cmd_pkg##*:}"
      command -v "$cmd" >/dev/null 2>&1 || MISSING_PKGS+=("$pkg")
    done
    if ! command -v java >/dev/null 2>&1; then
      MISSING_PKGS+=("openjdk-17-jdk-headless")
    fi
    if [[ ${#MISSING_PKGS[@]} -gt 0 ]]; then
      $SUDO apt-get update -qq
      $SUDO DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${MISSING_PKGS[@]}" libglu1-mesa >/dev/null
    fi
  fi

  mkdir -p "$SDK_ROOT"

  echo "==> [2/6] Checking Flutter SDK (stable)..."
  if ! command -v flutter >/dev/null 2>&1; then
    if [[ ! -d "$FLUTTER_DIR/.git" ]]; then
      git clone --depth 1 -b stable https://github.com/flutter/flutter.git "$FLUTTER_DIR"
    fi
    export PATH="$FLUTTER_DIR/bin:$PATH"
  fi
  flutter config --no-analytics >/dev/null 2>&1 || true
  flutter --version

  echo "==> [3/6] Checking Android SDK command-line tools..."
  export ANDROID_HOME="$ANDROID_DIR"
  export ANDROID_SDK_ROOT="$ANDROID_DIR"
  if [[ ! -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]]; then
    mkdir -p "$ANDROID_HOME/cmdline-tools"
    TMP_ZIP="$(mktemp /tmp/cmdline-tools.XXXXXX.zip)"
    curl -fsSL "$CMDLINE_URL" -o "$TMP_ZIP"
    TMP_UNZIP="$(mktemp -d /tmp/cmdline-extract.XXXXXX)"
    unzip -q "$TMP_ZIP" -d "$TMP_UNZIP"
    rm -rf "$ANDROID_HOME/cmdline-tools/latest"
    mv "$TMP_UNZIP/cmdline-tools" "$ANDROID_HOME/cmdline-tools/latest"
    rm -rf "$TMP_ZIP" "$TMP_UNZIP"
  fi
  export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"

  yes | sdkmanager --sdk_root="$ANDROID_HOME" --licenses >/dev/null 2>&1 || true
  sdkmanager --sdk_root="$ANDROID_HOME" \
    "platform-tools" \
    "platforms;android-35" \
    "build-tools;35.0.0" \
    "platforms;android-34" \
    "build-tools;34.0.0" >/dev/null

  flutter config --android-sdk "$ANDROID_HOME" >/dev/null
else
  [[ -d "$FLUTTER_DIR/bin" ]] && export PATH="$FLUTTER_DIR/bin:$PATH"
  if [[ -d "$ANDROID_DIR" ]]; then
    export ANDROID_HOME="$ANDROID_DIR"
    export ANDROID_SDK_ROOT="$ANDROID_DIR"
    export PATH="$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
  fi
fi

echo "==> [4/6] Generating Android scaffold & installing Dart packages..."
bash scripts/setup_android.sh
flutter pub get

echo "==> [5/6] Running static analysis & unit tests..."
flutter analyze --no-fatal-infos
flutter test --reporter expanded

echo "==> [6/6] Building release APKs (API_BASE_URL=$API_BASE_URL)..."
flutter build apk --release --split-per-abi \
  --dart-define=API_BASE_URL="$API_BASE_URL"
flutter build apk --release \
  --dart-define=API_BASE_URL="$API_BASE_URL"

mkdir -p dist_apks
cp -f build/app/outputs/flutter-apk/app-arm64-v8a-release.apk dist_apks/bellonime-arm64-v8a-release.apk
cp -f build/app/outputs/flutter-apk/app-armeabi-v7a-release.apk dist_apks/bellonime-armeabi-v7a-release.apk
cp -f build/app/outputs/flutter-apk/app-release.apk dist_apks/bellonime-universal-release.apk

echo ""
echo "==> Build complete! APK sizes:"
ls -lh dist_apks/*.apk
sha256sum dist_apks/*.apk > dist_apks/SHA256SUMS.txt
cat dist_apks/SHA256SUMS.txt

if [[ -n "$RELEASE_TAG" ]]; then
  echo ""
  echo "==> Publishing GitHub Release $RELEASE_TAG..."
  if gh release view "$RELEASE_TAG" >/dev/null 2>&1; then
    gh release upload "$RELEASE_TAG" dist_apks/*.apk dist_apks/SHA256SUMS.txt --clobber
  else
    NOTES="Native Android Flutter build (arm64-v8a, armeabi-v7a, universal). Backend: $API_BASE_URL"
    if [[ -f "CHANGELOG.md" ]]; then
      EXTRACTED="$(python3 - "$RELEASE_TAG" <<'PY'
import sys, pathlib
tag = sys.argv[1].lstrip('v')
lines = pathlib.Path('CHANGELOG.md').read_text().splitlines()
out, capture = [], False
for line in lines:
    if line.startswith('## '):
        if capture:
            break
        if tag in line:
            capture = True
            continue
    elif capture:
        out.append(line)
print('\n'.join(out).strip())
PY
)"
      if [[ -n "$EXTRACTED" ]]; then
        NOTES="$EXTRACTED"
      fi
    fi
    gh release create "$RELEASE_TAG" dist_apks/*.apk dist_apks/SHA256SUMS.txt \
      --title "BelloNime Android $RELEASE_TAG" \
      --notes "$NOTES"
  fi
fi

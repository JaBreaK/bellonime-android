#!/usr/bin/env bash
set -euo pipefail

# Generate Android scaffold using the installed Flutter version so AGP/Kotlin/Gradle always match cleanly.
if [ ! -d "android" ]; then
  echo "==> Generating Android scaffold via flutter create..."
  TMP_DIR="$(mktemp -d)"
  flutter create --platforms=android --org com.bellonime --project-name bellonime "$TMP_DIR/app" >/dev/null
  cp -r "$TMP_DIR/app/android" ./android
  rm -rf "$TMP_DIR"
fi

echo "==> Applying custom BelloNime Android manifest, dark splash & launcher icons..."
cp -f android_overrides/AndroidManifest.xml android/app/src/main/AndroidManifest.xml
cp -rf android_overrides/res/* android/app/src/main/res/

# Patch minSdk to 23 (required for flutter_inappwebview & modern TLS) and applicationId
GRADLE_KTS="android/app/build.gradle.kts"
GRADLE_GROOVY="android/app/build.gradle"

if [ -f "$GRADLE_KTS" ]; then
  python3 - "$GRADLE_KTS" <<'PY'
import re, sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
s = re.sub(r'applicationId\s*=\s*"[^"]+"', 'applicationId = "com.bellonime.app"', s)
s = re.sub(r'minSdk\s*=\s*flutter\.minSdkVersion', 'minSdk = maxOf(23, flutter.minSdkVersion)', s)
s = re.sub(r'minSdk\s*=\s*\d+', lambda m: 'minSdk = 23' if int(m.group(0).split('=')[1].strip()) < 23 else m.group(0), s)
p.write_text(s)
PY
  # Optional custom release keystore signing via key.properties
  if [ -f "android/key.properties" ]; then
    echo "==> Custom android/key.properties detected (configure signingConfigs if needed)."
  fi
elif [ -f "$GRADLE_GROOVY" ]; then
  python3 - "$GRADLE_GROOVY" <<'PY'
import re, sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
s = re.sub(r'applicationId\s+"[^"]+"', 'applicationId "com.bellonime.app"', s)
s = re.sub(r'minSdk\s*=?\s*flutter\.minSdkVersion', 'minSdk = 23', s)
s = re.sub(r'minSdkVersion\s+flutter\.minSdkVersion', 'minSdkVersion 23', s)
p.write_text(s)
PY
fi

echo "==> Android setup complete."

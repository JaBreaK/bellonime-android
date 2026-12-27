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

echo "==> Applying custom BelloNime Android manifest, FileProvider, MainActivity updater bridge & icons..."
cp -f android_overrides/AndroidManifest.xml android/app/src/main/AndroidManifest.xml
cp -rf android_overrides/res/* android/app/src/main/res/
cp -f android_overrides/proguard-rules.pro android/app/proguard-rules.pro

if [ -f "android_overrides/MainActivity.kt.template" ]; then
  MAIN_ACT="$(find android/app/src/main/kotlin -name 'MainActivity.kt' 2>/dev/null | head -n 1 || true)"
  if [ -n "$MAIN_ACT" ]; then
    PKG_NAME="$(grep -m 1 '^package ' "$MAIN_ACT" | awk '{print $2}' | tr -d '\r\n')"
    if [ -n "$PKG_NAME" ]; then
      sed "s/__BELLONIME_PACKAGE__/${PKG_NAME}/g" android_overrides/MainActivity.kt.template > "$MAIN_ACT"
      echo "==> Installed updater & notification MethodChannel into $MAIN_ACT (package $PKG_NAME)"
      if [ -f "android_overrides/NotificationCheckJobService.kt.template" ]; then
        JOB_DEST="$(dirname "$MAIN_ACT")/NotificationCheckJobService.kt"
        sed "s/__BELLONIME_PACKAGE__/${PKG_NAME}/g" android_overrides/NotificationCheckJobService.kt.template > "$JOB_DEST"
        echo "==> Installed background NotificationCheckJobService into $JOB_DEST"
      fi
    fi
  fi
fi

# Optional release keystore decoding from environment variables (never stored in repo)
if [ -n "${ANDROID_KEYSTORE_BASE64:-}" ] && [ -n "${ANDROID_KEYSTORE_PASSWORD:-}" ] && [ -n "${ANDROID_KEY_ALIAS:-}" ] && [ -n "${ANDROID_KEY_PASSWORD:-}" ]; then
  echo "==> Decoding release keystore from ANDROID_KEYSTORE_BASE64..."
  printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 -d > android/app/release-keystore.jks
  cat > android/key.properties <<EOF
storePassword=$ANDROID_KEYSTORE_PASSWORD
keyPassword=$ANDROID_KEY_PASSWORD
keyAlias=$ANDROID_KEY_ALIAS
storeFile=release-keystore.jks
EOF
fi

# Patch minSdk to 23 (required for flutter_inappwebview & modern TLS), applicationId & optional release signing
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

# R8: minify + shrink resources untuk release (keep rules di proguard-rules.pro)
if "isMinifyEnabled" not in s:
    s = re.sub(
        r'(getByName\("release"\)\s*\{)',
        r'\1\n            isMinifyEnabled = true\n            isShrinkResources = true\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")',
        s,
        count=1,
    )
    if "isMinifyEnabled" not in s:
        # Template lama: blok release { ... } di dalam buildTypes
        s = re.sub(
            r'(buildTypes\s*\{\s*release\s*\{)',
            r'\1\n            isMinifyEnabled = true\n            isShrinkResources = true\n            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")',
            s,
            count=1,
        )

key_props = p.parent.parent / "key.properties"
if key_props.exists() and "bellonimeReleaseSigning" not in s:
    imports = "import java.util.Properties\nimport java.io.FileInputStream\n\n"
    s = imports + s
    props_block = (
        "// bellonimeReleaseSigning\n"
        "val keystoreProperties = Properties()\n"
        "val keystorePropertiesFile = rootProject.file(\"key.properties\")\n"
        "if (keystorePropertiesFile.exists()) {\n"
        "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
        "}\n\n"
        "android {"
    )
    s = s.replace("android {", props_block, 1)
    signing_block = (
        "    signingConfigs {\n"
        "        create(\"release\") {\n"
        "            keyAlias = keystoreProperties.getProperty(\"keyAlias\")\n"
        "            keyPassword = keystoreProperties.getProperty(\"keyPassword\")\n"
        "            storeFile = file(keystoreProperties.getProperty(\"storeFile\"))\n"
        "            storePassword = keystoreProperties.getProperty(\"storePassword\")\n"
        "        }\n"
        "    }\n"
        "    buildTypes {"
    )
    s = s.replace("    buildTypes {", signing_block, 1)
    s = re.sub(
        r'signingConfig\s*=\s*signingConfigs\.getByName\("debug"\)',
        'signingConfig = signingConfigs.getByName("release")',
        s,
        count=1,
    )
p.write_text(s)
PY
  if [ -f "android/key.properties" ]; then
    echo "==> Configured custom release keystore signing in $GRADLE_KTS."
  fi
elif [ -f "$GRADLE_GROOVY" ]; then
  python3 - "$GRADLE_GROOVY" <<'PY'
import re, sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
s = re.sub(r'applicationId\s+"[^"]+"', 'applicationId "com.bellonime.app"', s)
s = re.sub(r'minSdk\s*=?\s*flutter\.minSdkVersion', 'minSdk = 23', s)
s = re.sub(r'minSdkVersion\s+flutter\.minSdkVersion', 'minSdkVersion 23', s)
if 'minifyEnabled' not in s:
    s = re.sub(
        r'(buildTypes\s*\{\s*release\s*\{)',
        r'\1\n            minifyEnabled true\n            shrinkResources true\n            proguardFiles getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro"',
        s,
        count=1,
    )
p.write_text(s)
PY
fi

echo "==> Android setup complete."

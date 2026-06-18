#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Janus"
BUNDLE_ID="com.janusapp.Janus"
MIN_SYSTEM_VERSION="14.0"
SIGNING_IDENTITY_NAME="Janus Local Development Code Signing"
SIGNING_IMPORT_PASSWORD="janus-local-dev"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
ENTITLEMENTS_PLIST="$APP_CONTENTS/Janus.entitlements"
APP_ICON_SOURCE="$ROOT_DIR/Resources/Janus.icns"
APP_ICON_NAME="Janus.icns"

init_signing_identity() {
  if security find-identity -p codesigning -v | grep -q "$SIGNING_IDENTITY_NAME"; then
    echo "Signing identity already exists: $SIGNING_IDENTITY_NAME"
    return 0
  fi

  CERT_DIR="$ROOT_DIR/.build/janus-signing"
  mkdir -p "$CERT_DIR"

  cat >"$CERT_DIR/openssl.cnf" <<CONFIG
[req]
distinguished_name = dn
prompt = no
x509_extensions = codesign_cert

[dn]
CN = $SIGNING_IDENTITY_NAME

[codesign_cert]
basicConstraints = critical, CA:true
keyUsage = critical, digitalSignature, keyCertSign
extendedKeyUsage = critical, codeSigning
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid:always,issuer
CONFIG

  openssl req \
    -x509 \
    -newkey rsa:2048 \
    -sha256 \
    -nodes \
    -days 3650 \
    -config "$CERT_DIR/openssl.cnf" \
    -extensions codesign_cert \
    -keyout "$CERT_DIR/janus-local.key" \
    -out "$CERT_DIR/janus-local.crt"

  openssl pkcs12 \
    -export \
    -legacy \
    -passout pass:"$SIGNING_IMPORT_PASSWORD" \
    -inkey "$CERT_DIR/janus-local.key" \
    -in "$CERT_DIR/janus-local.crt" \
    -out "$CERT_DIR/janus-local.p12"

  security import "$CERT_DIR/janus-local.p12" -k "$HOME/Library/Keychains/login.keychain-db" -P "$SIGNING_IMPORT_PASSWORD" -A -T /usr/bin/codesign
  security add-trusted-cert -d -r trustRoot -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" "$CERT_DIR/janus-local.crt"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
  echo "Created signing identity: $SIGNING_IDENTITY_NAME"
}

signing_identity() {
  if security find-identity -p codesigning -v | grep -q "$SIGNING_IDENTITY_NAME"; then
    printf "%s" "$SIGNING_IDENTITY_NAME"
  elif [[ "${JANUS_ALLOW_ADHOC_SIGNING:-}" == "1" ]]; then
    echo "warning: using ad-hoc signing because JANUS_ALLOW_ADHOC_SIGNING=1" >&2
    printf "-"
  else
    echo "error: signing identity not available: $SIGNING_IDENTITY_NAME" >&2
    echo "Run './script/build_and_run.sh --init-signing' outside the sandbox, then relaunch." >&2
    exit 3
  fi
}

if [[ "$MODE" == "--init-signing" || "$MODE" == "init-signing" ]]; then
  init_signing_identity
  exit 0
fi

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

swift build
BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS"
mkdir -p "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

if [[ -f "$APP_ICON_SOURCE" ]]; then
  cp "$APP_ICON_SOURCE" "$APP_RESOURCES/$APP_ICON_NAME"
fi

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$APP_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleIconFile</key>
  <string>$APP_ICON_NAME</string>
  <key>CFBundleName</key>
  <string>$APP_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
</dict>
</plist>
PLIST

cat >"$ENTITLEMENTS_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.get-task-allow</key>
  <true/>
</dict>
</plist>
PLIST

SIGNING_IDENTITY="$(signing_identity)"

/usr/bin/codesign \
  --force \
  --deep \
  --sign "$SIGNING_IDENTITY" \
  --identifier "$BUNDLE_ID" \
  --entitlements "$ENTITLEMENTS_PLIST" \
  "$APP_BUNDLE"

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$APP_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac

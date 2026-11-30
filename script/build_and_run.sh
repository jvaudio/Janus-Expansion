#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
APP_NAME="Janus"
BUNDLE_ID="com.janusapp.Janus"
MIN_SYSTEM_VERSION="14.0"
SIGNING_IDENTITY_NAME="${JANUS_DEVELOPMENT_SIGNING_IDENTITY:-Janus Local Development Code Signing}"
SIGNING_IMPORT_PASSWORD="janus-local-dev"
RELEASE_SIGNING_IDENTITY="${JANUS_RELEASE_SIGNING_IDENTITY:-Developer ID Application}"
APP_VERSION="${JANUS_APP_VERSION:-0.0.0-dev}"
APP_BUILD="${JANUS_APP_BUILD:-$(git rev-list --count HEAD)}"
RELEASE_ARCH="${JANUS_RELEASE_ARCH:-$(uname -m)}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# File Provider folders can reattach Finder metadata while codesign is running.
# Allow staging outside a synced workspace without moving the source checkout.
DIST_DIR="${JANUS_DIST_DIR:-$ROOT_DIR/dist}"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_FRAMEWORKS="$APP_CONTENTS/Frameworks"
APP_BINARY="$APP_MACOS/$APP_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
ENTITLEMENTS_PLIST="$ROOT_DIR/.build/Janus.entitlements"
APP_ICON_SOURCE="$ROOT_DIR/Resources/Janus.icns"
APP_ICON_NAME="Janus.icns"
SEMANTIC_SEARCH_SOURCE="$ROOT_DIR/Resources/SemanticSearch"
SPARKLE_FRAMEWORK_SOURCE="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
SPARKLE_GENERATE_APPCAST="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_appcast"
SPARKLE_SIGN_UPDATE="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/sign_update"
SPARKLE_GENERATE_KEYS="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin/generate_keys"
SPARKLE_FEED_URL="https://github.com/jvaudio/Janus-Expansion/releases/latest/download/appcast.xml"
SPARKLE_PUBLIC_KEY="9H2tVW4QonIcVIPJnfx+sUfgv/edDkDB9GCwTymUdZ4="
SPARKLE_KEY_ACCOUNT="${JANUS_SPARKLE_KEY_ACCOUNT:-com.janusapp.Janus}"
RELEASE_DOWNLOAD_PREFIX="https://github.com/jvaudio/Janus-Expansion/releases/download/v$APP_VERSION/"

is_release_mode() {
  [[ "$MODE" == "--release" || "$MODE" == "release" ]]
}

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
  security add-trusted-cert -r trustAsRoot -p codeSign -k "$HOME/Library/Keychains/login.keychain-db" "$CERT_DIR/janus-local.crt"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "" "$HOME/Library/Keychains/login.keychain-db" >/dev/null 2>&1 || true
  echo "Created signing identity: $SIGNING_IDENTITY_NAME"
}

signing_identity() {
  if is_release_mode; then
    if security find-identity -p codesigning -v | grep -q "$RELEASE_SIGNING_IDENTITY"; then
      printf "%s" "$RELEASE_SIGNING_IDENTITY"
      return 0
    fi

    echo "error: release signing identity not available: $RELEASE_SIGNING_IDENTITY" >&2
    echo "Set JANUS_RELEASE_SIGNING_IDENTITY to a valid Developer ID Application identity." >&2
    exit 4
  elif security find-identity -p codesigning -v | grep -q "$SIGNING_IDENTITY_NAME"; then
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

write_entitlements() {
  if is_release_mode; then
    cat >"$ENTITLEMENTS_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict/>
</plist>
PLIST
    return 0
  fi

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
}

verify_signed_app() {
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
}

remove_appledouble() {
  find "$1" -name '._*' -type f -delete
  # Finder/File Provider metadata on staged bundles also makes codesign fail.
  /usr/bin/xattr -dr com.apple.FinderInfo "$1" 2>/dev/null || true
  /usr/bin/xattr -dr com.apple.ResourceFork "$1" 2>/dev/null || true
}

sign_sparkle_component() {
  local target="$1"
  local signing_args=(
    --force
    --preserve-metadata=identifier,entitlements,flags
    --sign "$SIGNING_IDENTITY"
  )

  if is_release_mode; then
    signing_args+=(--options runtime --timestamp)
  fi

  /usr/bin/codesign "${signing_args[@]}" "$target"
  remove_appledouble "$APP_FRAMEWORKS/Sparkle.framework"
}

sign_embedded_sparkle() {
  local sparkle_version="$APP_FRAMEWORKS/Sparkle.framework/Versions/Current"

  sign_sparkle_component "$sparkle_version/Autoupdate"
  sign_sparkle_component "$sparkle_version/Updater.app"
  sign_sparkle_component "$sparkle_version/XPCServices/Downloader.xpc"
  sign_sparkle_component "$sparkle_version/XPCServices/Installer.xpc"
  sign_sparkle_component "$APP_FRAMEWORKS/Sparkle.framework"
}

generate_release_appcast() {
  local dmg_path="$1"
  local appcast_path="$DIST_DIR/appcast.xml"
  local appcast_input_dir
  local dmg_name
  local -a appcast_args

  if [[ ! -x "$SPARKLE_GENERATE_APPCAST" || ! -x "$SPARKLE_SIGN_UPDATE" || ! -x "$SPARKLE_GENERATE_KEYS" ]]; then
    echo "error: Sparkle release tools were not resolved under $ROOT_DIR/.build/artifacts" >&2
    exit 8
  fi

  local keychain_key_output
  local keychain_public_key
  if ! keychain_key_output="$("$SPARKLE_GENERATE_KEYS" --account "$SPARKLE_KEY_ACCOUNT" -p)"; then
    echo "error: could not read the Sparkle key for account $SPARKLE_KEY_ACCOUNT from the keychain (see the message above)" >&2
    exit 8
  fi
  keychain_public_key="$(printf '%s\n' "$keychain_key_output" | /usr/bin/tail -n 1 | /usr/bin/tr -d '[:space:]')"
  if [[ "$keychain_public_key" != "$SPARKLE_PUBLIC_KEY" ]]; then
    echo "error: the Sparkle key for account $SPARKLE_KEY_ACCOUNT does not match SPARKLE_PUBLIC_KEY ($SPARKLE_PUBLIC_KEY)" >&2
    echo "error: installed copies would reject this update; restore the matching private key before releasing" >&2
    exit 8
  fi

  appcast_input_dir="$(mktemp -d "${TMPDIR:-/tmp}/janus-appcast.XXXXXX")"
  dmg_name="$(basename "$dmg_path")"
  trap 'rm -rf "$appcast_input_dir"' RETURN
  COPYFILE_DISABLE=1 /bin/cp "$dmg_path" "$appcast_input_dir/$dmg_name"

  appcast_args=(
    --account "$SPARKLE_KEY_ACCOUNT"
    --download-url-prefix "$RELEASE_DOWNLOAD_PREFIX"
    --link "https://github.com/jvaudio/Janus-Expansion"
    --maximum-versions 1
    --maximum-deltas 0
    -o "$appcast_path"
  )

  if [[ -n "${JANUS_RELEASE_NOTES_PATH:-}" ]]; then
    if [[ ! -f "$JANUS_RELEASE_NOTES_PATH" ]]; then
      echo "error: release notes file not found: $JANUS_RELEASE_NOTES_PATH" >&2
      exit 8
    fi
    COPYFILE_DISABLE=1 /bin/cp \
      "$JANUS_RELEASE_NOTES_PATH" \
      "$appcast_input_dir/${dmg_name%.dmg}.md"
    appcast_args+=(--embed-release-notes)
  fi

  "$SPARKLE_GENERATE_APPCAST" "${appcast_args[@]}" "$appcast_input_dir"
  /usr/bin/xmllint --noout "$appcast_path"
  /usr/bin/grep -q "<sparkle:version>$APP_BUILD</sparkle:version>" "$appcast_path"
  /usr/bin/grep -q "<sparkle:shortVersionString>$APP_VERSION</sparkle:shortVersionString>" "$appcast_path"
  /usr/bin/grep -q 'sparkle:edSignature=' "$appcast_path"
  /usr/bin/grep -q '<!-- sparkle-signatures:' "$appcast_path"
  "$SPARKLE_SIGN_UPDATE" --account "$SPARKLE_KEY_ACCOUNT" --verify "$appcast_path"
  /usr/bin/shasum -a 256 "$appcast_path"
  trap - RETURN
  rm -rf "$appcast_input_dir"
}

package_release() {
  local dmg_path="$DIST_DIR/$APP_NAME-$APP_VERSION-$RELEASE_ARCH.dmg"
  rm -f "$dmg_path"
  /usr/bin/hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$APP_BUNDLE" \
    -ov \
    -format UDZO \
    "$dmg_path"
  /usr/bin/hdiutil verify "$dmg_path"
  /usr/bin/codesign \
    --force \
    --timestamp \
    --sign "$SIGNING_IDENTITY" \
    "$dmg_path"
  /usr/bin/codesign --verify --strict --verbose=2 "$dmg_path"
  /usr/bin/xcrun notarytool submit \
    "$dmg_path" \
    --keychain-profile "$JANUS_NOTARY_PROFILE" \
    --wait
  /usr/bin/xcrun stapler staple "$dmg_path"
  /usr/bin/xcrun stapler validate "$dmg_path"
  /usr/bin/hdiutil verify "$dmg_path"
  /usr/bin/codesign --verify --strict --verbose=2 "$dmg_path"
  /usr/sbin/spctl \
    --assess \
    --type open \
    --context context:primary-signature \
    --verbose \
    "$dmg_path"
  /usr/bin/shasum -a 256 "$dmg_path"
  generate_release_appcast "$dmg_path"
  echo "Signed and notarized release disk image verified at $dmg_path"
  echo "Signed Sparkle update feed verified at $DIST_DIR/appcast.xml"
}

if [[ "$MODE" == "--init-signing" || "$MODE" == "init-signing" ]]; then
  init_signing_identity
  exit 0
fi

if is_release_mode; then
  if [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([.-][A-Za-z0-9]+)*$ ]]; then
    echo "error: set JANUS_APP_VERSION to a semantic version such as 0.1.6" >&2
    exit 5
  fi
  if [[ ! "$APP_BUILD" =~ ^[0-9]+$ ]] || (( APP_BUILD < 1 )); then
    echo "error: JANUS_APP_BUILD must be a positive integer" >&2
    exit 5
  fi
  if [[ -z "${JANUS_NOTARY_PROFILE:-}" ]]; then
    echo "error: JANUS_NOTARY_PROFILE is required for release builds" >&2
    echo "Configure a notarytool keychain profile before creating a distributable DMG." >&2
    exit 6
  fi
fi

pkill -x "$APP_NAME" >/dev/null 2>&1 || true

# External volumes can add AppleDouble headers to SwiftPM binary artifacts.
# Remove only generated metadata before the compiler imports Sparkle's headers.
find "$ROOT_DIR/.build/artifacts/sparkle" -name '._*' -type f -delete 2>/dev/null || true

if is_release_mode; then
  swift build -c release
  BUILD_BINARY="$(swift build -c release --show-bin-path)/$APP_NAME"
else
  swift build
  BUILD_BINARY="$(swift build --show-bin-path)/$APP_NAME"
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS"
mkdir -p "$APP_RESOURCES"
mkdir -p "$APP_FRAMEWORKS"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"

if [[ ! -d "$SPARKLE_FRAMEWORK_SOURCE" ]]; then
  echo "error: Sparkle framework artifact was not resolved at $SPARKLE_FRAMEWORK_SOURCE" >&2
  exit 7
fi
/usr/bin/ditto --norsrc --noextattr "$SPARKLE_FRAMEWORK_SOURCE" "$APP_FRAMEWORKS/Sparkle.framework"

if ! /usr/bin/otool -l "$APP_BINARY" | grep -q '@executable_path/../Frameworks'; then
  /usr/bin/install_name_tool -add_rpath '@executable_path/../Frameworks' "$APP_BINARY"
fi

if [[ -f "$APP_ICON_SOURCE" ]]; then
  cp "$APP_ICON_SOURCE" "$APP_RESOURCES/$APP_ICON_NAME"
fi

# Semantic search: the compiled MiniLM model, its WordPiece vocabulary, and its license.
if [[ ! -d "$SEMANTIC_SEARCH_SOURCE/MiniLM.mlmodelc" || ! -f "$SEMANTIC_SEARCH_SOURCE/vocab.txt" ]]; then
  echo "error: semantic search model missing at $SEMANTIC_SEARCH_SOURCE" >&2
  exit 9
fi
/usr/bin/ditto --norsrc --noextattr "$SEMANTIC_SEARCH_SOURCE" "$APP_RESOURCES/SemanticSearch"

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
  <key>CFBundleShortVersionString</key>
  <string>$APP_VERSION</string>
  <key>CFBundleVersion</key>
  <string>$APP_BUILD</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>$BUNDLE_ID.snippet</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>janus</string>
      </array>
    </dict>
  </array>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>SUFeedURL</key>
  <string>$SPARKLE_FEED_URL</string>
  <key>SUPublicEDKey</key>
  <string>$SPARKLE_PUBLIC_KEY</string>
  <key>SUEnableAutomaticChecks</key>
  <true/>
  <key>SUAutomaticallyUpdate</key>
  <false/>
  <key>SUScheduledCheckInterval</key>
  <integer>86400</integer>
  <key>SUEnableSystemProfiling</key>
  <false/>
  <key>SUVerifyUpdateBeforeExtraction</key>
  <true/>
  <key>SURequireSignedFeed</key>
  <true/>
</dict>
</plist>
PLIST

write_entitlements

# External drives may create AppleDouble sidecars that codesign rejects as
# unexpected bundle subcomponents.
remove_appledouble "$APP_BUNDLE"

SIGNING_IDENTITY="$(signing_identity)"
sign_embedded_sparkle
remove_appledouble "$APP_BUNDLE"

if is_release_mode; then
  /usr/bin/codesign \
    --force \
    --options runtime \
    --timestamp \
    --sign "$SIGNING_IDENTITY" \
    --identifier "$BUNDLE_ID" \
    --entitlements "$ENTITLEMENTS_PLIST" \
    "$APP_BUNDLE"
  remove_appledouble "$APP_BUNDLE"
  verify_signed_app
else
  /usr/bin/codesign \
    --force \
    --sign "$SIGNING_IDENTITY" \
    --identifier "$BUNDLE_ID" \
    --entitlements "$ENTITLEMENTS_PLIST" \
    "$APP_BUNDLE"
  remove_appledouble "$APP_BUNDLE"
fi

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
  --release|release)
    package_release
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify|--release]" >&2
    exit 2
    ;;
esac

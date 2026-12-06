#!/usr/bin/env bash
# =============================================================================
# oh-my-ai-quota — Build, Developer ID Sign, Apple Notarize, Staple & Publish
#
# Usage:
#   ./scripts/release.sh                     # Build + Sign + Notarize current VERSION
#   ./scripts/release.sh 1.0.1 --publish     # Bump VERSION -> Build -> Notarize -> Push & GitHub Release
#   ./scripts/release.sh --publish           # Publish current VERSION to GitHub Releases
#   ./scripts/release.sh --skip-notary       # Fast local Developer ID build (no notarization)
# =============================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

REPO="Canine89/oh-my-ai-quota"
APP_BUNDLE_NAME="oh-my-ai-quota.app"
BUNDLE_ID="com.canine89.oh-my-ai-quota"
VOL_NAME="Oh My AI Quota"
DEV_ID="${OMAIQ_SIGN_IDENTITY:-Developer ID Application}"
NOTARY_PROFILE="${OMAIQ_NOTARY_PROFILE:-oh-my-opensnap}"
DIST="$ROOT/dist"

VERSION_ARG=""
PUBLISH=0
SKIP_NOTARY=0

for a in "$@"; do
  case "$a" in
    --publish) PUBLISH=1 ;;
    --skip-notary) SKIP_NOTARY=1 ;;
    --*) echo "✗ Unknown option: $a" >&2; exit 1 ;;
    *) VERSION_ARG="$a" ;;
  esac
done

if [ -n "$VERSION_ARG" ]; then
  echo "$VERSION_ARG" > "$ROOT/VERSION"
fi
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
BUILD_NUM="$(date +%Y%m%d%H%M)"
echo "==> Releasing oh-my-ai-quota v$VERSION (build $BUILD_NUM)"

# 1. Verify Developer ID identity
echo "==> [1/7] Checking Developer ID signing identity..."
SIGN_LINE="$(security find-identity -v -p codesigning 2>/dev/null | grep -F "$DEV_ID" | head -n 1 || true)"
if [ -z "$SIGN_LINE" ]; then
  echo "✗ '$DEV_ID' certificate not found in Keychain." >&2
  exit 1
fi
SIGN_IDENTITY="$(echo "$SIGN_LINE" | sed -E 's/.*"([^"]+)".*/\1/')"
echo "    Using: $SIGN_IDENTITY"

# 2. Build Web UI
echo "==> [2/7] Building web UI (Vite + TypeScript + bundled fonts)..."
(cd "$ROOT/web" && npm run build)

# 3. Build Native Swift Release Binary
echo "==> [3/7] Building Swift release binary..."
(cd "$ROOT/native" && swift build -c release)

# 4. Generate App Icon & Assemble .app Bundle
echo "==> [4/7] Assembling $APP_BUNDLE_NAME..."
ICONSET="$ROOT/.icon.iconset"
rm -rf "$ICONSET" "$ROOT/.icon_1024.png" "$ROOT/.AppIcon.icns" "$DIST"
mkdir -p "$ICONSET" "$DIST"

swift "$ROOT/native/make_icon.swift" "$ROOT/.icon_1024.png"
for sz in 16 32 128 256 512; do
  sips -z $sz $sz "$ROOT/.icon_1024.png" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
  dbl=$((sz * 2))
  sips -z $dbl $dbl "$ROOT/.icon_1024.png" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$ROOT/.AppIcon.icns"

APP="$DIST/$APP_BUNDLE_NAME"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"
cp "$ROOT/native/.build/release/QuotaMeter" "$APP/Contents/MacOS/QuotaMeter"
cp -R "$ROOT/web/dist/"* "$APP/Contents/Resources/web/"
cp "$ROOT/.AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>ko</string>
  <key>CFBundleDisplayName</key>
  <string>Oh My AI Quota</string>
  <key>CFBundleExecutable</key>
  <string>QuotaMeter</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Oh My AI Quota</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$BUILD_NUM</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
PLIST

rm -rf "$ICONSET" "$ROOT/.icon_1024.png" "$ROOT/.AppIcon.icns"

# 5. Developer ID Code Signing (Hardened Runtime + Secure Timestamp)
echo "==> [5/7] Signing $APP_BUNDLE_NAME with Developer ID (Hardened Runtime)..."
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP/Contents/MacOS/QuotaMeter"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
echo "    App signature verified ✓"

APP_ZIP="$DIST/oh-my-ai-quota-$VERSION.zip"
DMG="$DIST/oh-my-ai-quota-$VERSION.dmg"

if [ "$SKIP_NOTARY" = "0" ]; then
  echo "==> [6/7] Submitting .app to Apple Notarization (profile: $NOTARY_PROFILE)..."
  PRE_ZIP="$DIST/.pre-notary.zip"
  ditto -c -k --keepParent "$APP" "$PRE_ZIP"
  xcrun notarytool submit "$PRE_ZIP" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$DIST/notary-app-$VERSION.json"
  rm -f "$PRE_ZIP"

  STATUS="$(python3 -c "import json; d=json.load(open('$DIST/notary-app-$VERSION.json')); print(d.get('status',''))")"
  if [ "$STATUS" != "Accepted" ]; then
    echo "✗ App notarization failed (status=$STATUS):" >&2
    cat "$DIST/notary-app-$VERSION.json" >&2
    exit 1
  fi
  echo "    App notarization Accepted ✓"

  echo "    Stapling notarization ticket to .app..."
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"
  spctl --assess --type execute --verbose=4 "$APP"
  echo "    Gatekeeper assessment PASSED ✓"

  # Create final stapled ZIP for in-app auto-updater
  ditto -c -k --keepParent "$APP" "$APP_ZIP"

  # Build DMG containing the stapled .app + Applications symlink
  echo "    Building & notarizing DMG..."
  STAGING="$(mktemp -d)"
  cp -R "$APP" "$STAGING/"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGING"

  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json > "$DIST/notary-dmg-$VERSION.json"
  DMG_STATUS="$(python3 -c "import json; d=json.load(open('$DIST/notary-dmg-$VERSION.json')); print(d.get('status',''))")"
  if [ "$DMG_STATUS" != "Accepted" ]; then
    echo "✗ DMG notarization failed (status=$DMG_STATUS):" >&2
    cat "$DIST/notary-dmg-$VERSION.json" >&2
    exit 1
  fi
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  echo "    DMG notarization & stapling PASSED ✓"
else
  echo "==> [6/7] Skipping notarization (--skip-notary), packaging local ZIP & DMG..."
  ditto -c -k --keepParent "$APP" "$APP_ZIP"
  STAGING="$(mktemp -d)"
  cp -R "$APP" "$STAGING/"
  ln -s /Applications "$STAGING/Applications"
  hdiutil create -volname "$VOL_NAME" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGING"
fi

# Copy signed/notarized .app to project root for immediate local launch
rm -rf "$ROOT/$APP_BUNDLE_NAME"
cp -R "$APP" "$ROOT/$APP_BUNDLE_NAME"

# 7. Publish to GitHub Releases if --publish
if [ "$PUBLISH" = "1" ]; then
  echo "==> [7/7] Publishing GitHub Release v$VERSION to $REPO..."
  if [ -n "$(git status --porcelain)" ]; then
    git add -A
    git commit -m "release: v$VERSION" || true
  fi
  git push origin HEAD:main

  TAG="v$VERSION"
  NOTES_FILE="$(mktemp)"
  NOTES="$(awk -v v="$VERSION" '$0 ~ ("^## " v "( |$)"){f=1;next} /^## /{f=0} f' "$ROOT/CHANGELOG.md" 2>/dev/null || true)"
  cat > "$NOTES_FILE" << NOTES
${NOTES:-- 기능 개선 및 안정성 업데이트}

---
### 설치 방법 (Apple 공증 완료)
1. 아래 **\`oh-my-ai-quota-$VERSION.dmg\`** 파일을 다운로드해 열고 **\`oh-my-ai-quota.app\`** 을 **Applications** 폴더로 드래그하세요.
2. Apple Developer ID 서명 및 공식 공증(Notarization)이 완료되어 macOS Gatekeeper 경고 없이 바로 실행됩니다.
3. 이미 설치하신 분은 앱 상단의 **업데이트 알림 신호** 또는 메뉴 막대의 **업데이트 확인**으로 원클릭 자동 업데이트됩니다.
NOTES

  if gh release view "$TAG" --repo "$REPO" >/dev/null 2>&1; then
    gh release upload "$TAG" "$DMG" "$APP_ZIP" --repo "$REPO" --clobber
  else
    gh release create "$TAG" "$DMG" "$APP_ZIP" \
      --repo "$REPO" \
      --title "Oh My AI Quota v$VERSION" \
      --notes-file "$NOTES_FILE"
  fi
  rm -f "$NOTES_FILE"
  echo "==> Published! https://github.com/$REPO/releases/tag/$TAG"
else
  echo "==> [7/7] Build complete (local only). Pass --publish to push to GitHub Releases."
fi

echo "==> Artifacts:"
echo "    App: $ROOT/$APP_BUNDLE_NAME"
echo "    DMG: $DMG"
echo "    ZIP: $APP_ZIP"

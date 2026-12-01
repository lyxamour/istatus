#!/bin/bash

### Release 构建：ad-hoc 签名（CODE_SIGN_IDENTITY=-，无证书身份）→ istatus.app → zip → dmg。
### 本地构建不设 SPARKLE_PUBLIC_ED_KEY：无公钥 → updater 不启动（无自动更新、无检查入口）。
### 正式发布（CI）设 SPARKLE_PUBLIC_ED_KEY：注入 Info.plist 后重新 ad-hoc 签名。
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build/release}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
# CONFIGURATION=Debug 供 make build 复用同一组 xcodebuild 参数；默认 Release
CONFIGURATION="${CONFIGURATION:-Release}"
python3 -c 'import subprocess, sys
try:
    result = subprocess.run(sys.argv[1:], timeout=900)
    sys.exit(result.returncode)
except subprocess.TimeoutExpired:
    print("xcodebuild exceeded 900 seconds", file=sys.stderr)
    sys.exit(124)' xcodebuild -project "$ROOT/istatus.xcodeproj" -scheme istatus -configuration "$CONFIGURATION" -derivedDataPath "$OUT/DerivedData" -destination 'generic/platform=macOS' CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES build
APP="$OUT/DerivedData/Build/Products/$CONFIGURATION/istatus.app"
test -d "$APP"
# 非 Release（make build）只编译，不注入 Sparkle 键、不打包
[ "$CONFIGURATION" = Release ] || exit 0
PLIST="$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy
# SUFeedURL：GENERATE_INFOPLIST_FILE 不保证收录自定义键，打包期兜底写入
$PB -c 'Add :SUFeedURL string https://github.com/lyxamour/istatus/releases/latest/download/appcast.xml' "$PLIST" 2>/dev/null \
  || $PB -c 'Set :SUFeedURL https://github.com/lyxamour/istatus/releases/latest/download/appcast.xml' "$PLIST"
# 正式发布：注入 Ed25519 公钥
if [ -n "${SPARKLE_PUBLIC_ED_KEY:-}" ]; then
  $PB -c "Add :SUPublicEDKey string $SPARKLE_PUBLIC_ED_KEY" "$PLIST" 2>/dev/null \
    || $PB -c "Set :SUPublicEDKey $SPARKLE_PUBLIC_ED_KEY" "$PLIST"
fi
# Info.plist 动过即签名失效，重签 ad-hoc 后再验
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
ditto -c -k --keepParent "$APP" "$OUT/istatus.app.zip"
unzip -tq "$OUT/istatus.app.zip"
hdiutil create -volname istatus -srcfolder "$APP" -ov -format UDZO "$OUT/istatus.dmg" >/dev/null
printf 'App: %s\nZIP: %s\nDMG: %s\n' "$APP" "$OUT/istatus.app.zip" "$OUT/istatus.dmg"

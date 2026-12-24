#!/usr/bin/env bash
# 编译不签名的安装包（在 ios/ 下运行，先 xcodegen generate）：bash ci/build-ipa.sh <输出的 ipa 路径>
# 版本号取 project.yml 的 MARKETING_VERSION；build 号用编译时间（年月日时分，越来越大）。试改测试和出包共用这一份。
set -euo pipefail
out=$1
ver=$(sed -nE 's/^ *MARKETING_VERSION: *"([^"]+)".*/\1/p' project.yml | head -1)
xcodebuild build -project FitTime.xcodeproj -scheme FitTime -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' \
  -derivedDataPath build CURRENT_PROJECT_VERSION="$(date -u +%y%m%d%H%M)" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" -quiet
app=build/Build/Products/Release-iphoneos/FitTime.app
[ ! -e "$app/bridge.js" ] || { echo "::error::2.19 起 App 不带网页，不该有 bridge.js"; exit 1; }
[ -d "$app/PlugIns/FitTimeWidget.appex" ] || { echo "::error::实时活动小组件（FitTimeWidget.appex）没打包进 App"; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$app/Info.plist")" = "$ver" ] || { echo "::error::App 版本号不对"; exit 1; }
# 不签名编出来的包没有权限信息：用临时签名（-）把 App Group 权限写进去，AltStore / Sideloadly 安装时照着它换成自己的签名
codesign --force --sign - --entitlements FitTimeWidget/FitTimeWidget.entitlements "$app/PlugIns/FitTimeWidget.appex"
codesign --force --sign - --entitlements FitTime/FitTime.entitlements "$app"
codesign -d --entitlements - "$app/PlugIns/FitTimeWidget.appex" 2>/dev/null | grep -q group.com.fittime.ios || { echo "::error::小组件没有 App Group 权限"; exit 1; }
codesign -d --entitlements - "$app" 2>/dev/null | grep -q group.com.fittime.ios || { echo "::error::App 没有 App Group 权限"; exit 1; }
rm -rf Payload && mkdir -p Payload "$(dirname "$out")" && cp -R "$app" Payload/
zip -qry "$out" Payload
echo "ipa $ver $(du -k "$out" | cut -f1) KB"

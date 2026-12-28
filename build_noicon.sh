#!/bin/bash
# 四季（Siji）构建脚本  版本见下面 VERSION：本机自签构建，产物在 build/四季.app
VERSION="1.7.51"
set -e
cd "$(dirname "$0")"
command -v xcodegen >/dev/null || { echo "需要 xcodegen：brew install xcodegen"; exit 1; }

# （图标资源沿用 Support/Assets.car 与 Support/AppIcon.icns，actool 在当前沙箱下不可用）

xcodegen generate
xcodebuild -project Siji.xcodeproj -target Siji -configuration Release \
  -arch arm64 CONFIGURATION_BUILD_DIR="$PWD/build" CODE_SIGNING_ALLOWED=NO build
# 小组件扩展的版本号必须跟着发版一起涨：chronod 按 appex 的 CFBundleVersion 缓存清单
BUILD_NUM=$(echo "$VERSION" | tr -d '.')
for plist in "build/四季.app/Contents/PlugIns/SijiWidget.appex/Contents/Info.plist" "build/四季.app/Contents/Info.plist"; do
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :CFBundleShortVersionString string $VERSION" "$plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUM" "$plist" 2>/dev/null || \
    /usr/libexec/PlistBuddy -c "Add :CFBundleVersion string $BUILD_NUM" "$plist"
done
echo "版本戳：$VERSION ($BUILD_NUM)"

if security find-identity -v -p codesigning | grep -q "Apple Development"; then
  ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')
  codesign --force --timestamp=none --options runtime \
    --entitlements Entitlements/Widget.entitlements -s "$ID" "build/四季.app/Contents/PlugIns/SijiWidget.appex"
  codesign --force --timestamp=none --options runtime \
    --entitlements Entitlements/App.entitlements -s "$ID" "build/四季.app"
  echo "已签名：$ID"
fi
echo "完成：build/四季.app"

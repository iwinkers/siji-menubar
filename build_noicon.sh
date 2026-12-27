#!/bin/bash
# 四季（Siji）构建脚本  版本见下面 VERSION：本机自签构建，产物在 build/四季.app
VERSION="1.7.11"
set -e
cd "$(dirname "$0")"
command -v xcodegen >/dev/null || { echo "需要 xcodegen：brew install xcodegen"; exit 1; }

# （图标资源沿用 Support/Assets.car 与 Support/AppIcon.icns，actool 在当前沙箱下不可用）

xcodegen generate
xcodebuild -project Siji.xcodeproj -target Siji -configuration Release \
  -arch arm64 CONFIGURATION_BUILD_DIR="$PWD/build" CODE_SIGNING_ALLOWED=NO build
if security find-identity -v -p codesigning | grep -q "Apple Development"; then
  ID=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/{print $2; exit}')
  codesign --force --timestamp=none --options runtime \
    --entitlements Entitlements/Widget.entitlements -s "$ID" "build/四季.app/Contents/PlugIns/SijiWidget.appex"
  codesign --force --timestamp=none --options runtime \
    --entitlements Entitlements/App.entitlements -s "$ID" "build/四季.app"
  echo "已签名：$ID"
fi
echo "完成：build/四季.app"

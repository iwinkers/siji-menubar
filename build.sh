#!/bin/bash
# 四季（Siji）构建脚本  版本见下面 VERSION：本机自签构建，产物在 build/四季.app
VERSION="1.0.25"
set -e
cd "$(dirname "$0")"
command -v xcodegen >/dev/null || { echo "需要 xcodegen：brew install xcodegen"; exit 1; }

# 用 Icon Composer 图标（Support/AppIcon.icon，浅色/深色两套外观）编译出
# Assets.car + AppIcon.icns，让系统按浅色/深色自动切换 App 图标
mkdir -p "$PWD/build/IconCompile"
xcrun --sdk macosx actool "$PWD/Support/AppIcon.icon" \
  --compile "$PWD/build/IconCompile" --platform macosx --minimum-deployment-target 26.0 \
  --app-icon AppIcon --output-partial-info-plist "$PWD/build/IconCompile/icon.plist" > /dev/null
cp "$PWD/build/IconCompile/Assets.car" Support/Assets.car

# AppIcon.icns 自己按浅色那张整图生成全尺寸（actool 给 .icon 的 icns 不含 512/1024，
# 启动台这类按大尺寸取图的地方会取不到，表现为空白占位图）
rm -rf "$PWD/build/IconCompile/AppIcon.iconset"
mkdir -p "$PWD/build/IconCompile/AppIcon.iconset"
for spec in "16 1" "16 2" "32 1" "32 2" "128 1" "128 2" "256 1" "256 2" "512 1" "512 2"; do
  base=${spec%% *}; scale=${spec##* }
  px=$((base * scale))
  if [ "$scale" = "2" ]; then out="$PWD/build/IconCompile/AppIcon.iconset/icon_${base}x${base}@2x.png"
  else out="$PWD/build/IconCompile/AppIcon.iconset/icon_${base}x${base}.png"; fi
  sips -z $px $px "$PWD/Support/icon-light.png" --out "$out" > /dev/null
done
iconutil -c icns "$PWD/build/IconCompile/AppIcon.iconset" -o Support/AppIcon.icns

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

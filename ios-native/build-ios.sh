#!/bin/bash
# ==============================================================================
# 九日App iOS 原生壳构建脚本（在 GitHub Actions 的 macOS runner 上执行）
#
# 思路：不用 Cordova，也不用 Xcode 工程文件。
#       直接用 swiftc 交叉编译出 iOS 设备二进制，
#       再手工组装成 .app bundle，最后打包成未签名 IPA。
#
# 为什么不用 Cordova：
#   1. 前端零 Cordova 插件依赖（只用 WKWebView + localStorage）
#   2. cordova-ios 7.1.1 不支持 UIScene 生命周期，iOS 26 起会被系统拒绝
#   3. 少了 npm / CocoaPods / cordova CLI 三条网络与版本坑
#   4. 少了 Xcode 工程里那堆 "requires a development team" 签名设置
#
# 产物：未签名 IPA（Payload/Jiuri.app）
#       用户在 Windows 上用 Sideloadly / AltStore 用自己的 Apple ID 现场签名安装
# ==============================================================================
set -uo pipefail

SRC_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_DIR="$(cd "$SRC_DIR/.." && pwd)"
BUILD_DIR="$SRC_DIR/build"
APP_NAME="Jiuri"
BUNDLE_ID="cn.coupleapp"
VERSION="${1:-1.1.0}"
DEPLOY_TARGET="15.0"
IPA_OUT="$REPO_DIR/artifacts/九日App-v${VERSION}-unsigned.ipa"
ICON_SRC="$REPO_DIR/couple-app/res/ios/icon/icon-1024.png"

log()  { echo "[build-ios] $*"; }
fail() { echo "[build-ios][ERROR] $*" >&2; exit 1; }

rm -rf "$BUILD_DIR"
mkdir -p "$BUILD_DIR"
cd "$SRC_DIR"

# --------------------------------------------------------------------------
# 0. 环境自检
# --------------------------------------------------------------------------
log "Xcode 版本："
xcodebuild -version 2>&1 | sed 's/^/    /' || true

SDK_PATH="$(xcrun --sdk iphoneos --show-sdk-path 2>/dev/null || true)"
[ -n "$SDK_PATH" ] && [ -d "$SDK_PATH" ] || fail "找不到 iOS SDK（xcrun --sdk iphoneos）"
SDK_VER="$(xcrun --sdk iphoneos --show-sdk-version 2>/dev/null || true)"
log "iOS SDK：$SDK_PATH (version ${SDK_VER:-未知})"

# --------------------------------------------------------------------------
# 1. 编译 Swift 源码 → iOS 设备二进制（arm64）
#
#    主方案：-parse-as-library + @main 入口（与 Xcode 模板一致）
#    备选：若 @main 在某些 SDK 上编译不过，退回 UIApplicationMain 方式
# --------------------------------------------------------------------------
compile_main() {
  xcrun --sdk iphoneos swiftc \
    -target "arm64-apple-ios${DEPLOY_TARGET}" \
    -sdk "$SDK_PATH" \
    -swift-version 5 \
    -parse-as-library \
    -emit-executable \
    -O \
    -framework UIKit \
    -framework WebKit \
    -o "$BUILD_DIR/$APP_NAME" \
    AppDelegate.swift SceneDelegate.swift
}

compile_fallback() {
  log "主编译方案失败，改用 UIApplicationMain 入口重试"
  local TMP="$BUILD_DIR/fallback-src"
  mkdir -p "$TMP"
  # 去掉 @main 标记，改由 main.swift 显式调用 UIApplicationMain
  sed 's/^@main$//' AppDelegate.swift > "$TMP/AppDelegate.swift"
  cp SceneDelegate.swift "$TMP/SceneDelegate.swift"
  cat > "$TMP/main.swift" <<'SWIFT'
import UIKit
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(AppDelegate.self))
SWIFT
  xcrun --sdk iphoneos swiftc \
    -target "arm64-apple-ios${DEPLOY_TARGET}" \
    -sdk "$SDK_PATH" \
    -swift-version 5 \
    -emit-executable \
    -O \
    -framework UIKit \
    -framework WebKit \
    -o "$BUILD_DIR/$APP_NAME" \
    "$TMP/AppDelegate.swift" "$TMP/SceneDelegate.swift" "$TMP/main.swift"
}

if ! compile_main 2> "$BUILD_DIR/compile.log"; then
  tail -40 "$BUILD_DIR/compile.log" >&2
  if ! compile_fallback 2>> "$BUILD_DIR/compile.log"; then
    tail -40 "$BUILD_DIR/compile.log" >&2
    fail "Swift 编译失败"
  fi
fi
log "编译完成：$BUILD_DIR/$APP_NAME"
file "$BUILD_DIR/$APP_NAME" | sed 's/^/    /'

# --------------------------------------------------------------------------
# 2. 启动画面 storyboard（ibtool 编译；失败则退回 UILaunchScreen 空字典）
#
#    注意：ibtool --compile <dir> 会清空 <dir>！
#    所以必须用独立子目录，绝不能让它输出到 $BUILD_DIR，
#    否则会把上一步刚编译好的二进制和 .app bundle 一起删掉。
#
#    另外：源文件也必须放在 ibtool 输出目录之外。
#    之前把 .storyboard 源和 --compile 目录设成同一个，
#    结果 ibtool 清空目录时把源文件也一起干掉了，
#    编译产物 storyboardc 没生成，但退出码是 0 → LAUNCH_OK 被误判成 1，
#    plist 里写了 UILaunchStoryboardName=LaunchScreen，bundle 里却没有
#    LaunchScreen.storyboardc → 装机后启动即白屏。
#    现在：源在 launch-src/，输出在 launch/，两者物理隔离。
# --------------------------------------------------------------------------
LAUNCH_OK=0
LAUNCH_SRC_DIR="$BUILD_DIR/launch-src"
LAUNCH_DIR="$BUILD_DIR/launch"
rm -rf "$LAUNCH_SRC_DIR" "$LAUNCH_DIR"
mkdir -p "$LAUNCH_SRC_DIR" "$LAUNCH_DIR"
cat > "$LAUNCH_SRC_DIR/LaunchScreen.storyboard" <<'SB'
<?xml version="1.0" encoding="UTF-8"?>
<document type="com.apple.InterfaceBuilder3.CocoaTouch.Storyboard.XIB" version="3.0" toolsVersion="22154" targetRuntime="iOS.CocoaTouch" propertyAccessControl="none" useAutolayout="YES" launchScreen="YES" useTraitCollections="YES" useSafeAreas="YES" colorMatched="YES" initialViewController="01J-lp-oVM">
    <dependencies>
        <plugIn identifier="com.apple.InterfaceBuilder.IBCocoaTouchPlugin" version="22131"/>
        <capability name="Safe area layout guides" minToolsVersion="9.0"/>
        <capability name="System colors in document resources" minToolsVersion="11.0"/>
        <capability name="documents saved in the Xcode 8 format" minToolsVersion="8.0"/>
    </dependencies>
    <scenes>
        <scene sceneID="EHf-IW-A2E">
            <objects>
                <viewController id="01J-lp-oVM" sceneMemberID="viewController">
                    <view key="view" contentMode="scaleToFill" id="Ze5-6b-2t3">
                        <rect key="frame" x="0.0" y="0.0" width="393" height="852"/>
                        <autoresizingMask key="autoresizingMask" widthSizable="YES" heightSizable="YES"/>
                        <color key="backgroundColor" red="1" green="0.96" blue="0.97" alpha="1" colorSpace="custom" customColorSpace="sRGB"/>
                        <viewLayoutGuide key="safeArea" id="6Tk-OE-BBY"/>
                    </view>
                </viewController>
                <placeholder placeholderIdentifier="IBFirstResponder" id="iYj-Kq-Ea1" userLabel="First Responder" sceneMemberID="firstResponder"/>
            </objects>
            <point key="canvasLocation" x="53" y="375"/>
        </scene>
    </scenes>
</document>
SB
if xcrun ibtool --errors --warnings --notices \
     --minimum-deployment-target "$DEPLOY_TARGET" \
     --target-device iphone --target-device ipad \
     --compile "$LAUNCH_DIR" "$LAUNCH_SRC_DIR/LaunchScreen.storyboard" 2> "$BUILD_DIR/ibtool.log"; then
  # ibtool 退出码为 0 不代表产物真的存在，必须实测目录
  if [ -d "$LAUNCH_DIR/LaunchScreen.storyboardc" ]; then
    LAUNCH_OK=1
    log "启动画面编译成功（storyboardc 已生成）"
  else
    log "ibtool 退出码为 0 但没产出 storyboardc，按失败处理"
    tail -10 "$BUILD_DIR/ibtool.log" >&2
  fi
else
  log "启动画面编译失败（将退回 UILaunchScreen 空字典，不影响运行）"
  tail -10 "$BUILD_DIR/ibtool.log" >&2
fi

# --------------------------------------------------------------------------
# 3. 图标 + 启动屏底色（actool 编译整个 xcassets）
#
#    必须排在组装 bundle / 生成 Info.plist 之前：
#    Info.plist 里要写 UILaunchScreen.UIColorName，
#    只有先知道颜色集真的编进了 Assets.car 才能写这个键。
#
#    actool 失败时退回松散 PNG 图标（CFBundleIconFiles），启动屏退回空字典。
# --------------------------------------------------------------------------
ICON_OK=0
LAUNCH_COLOR_OK=0
if [ -f "$ICON_SRC" ]; then
  XCA="$BUILD_DIR/AppIcon.xcassets"
  mkdir -p "$XCA/AppIcon.appiconset" "$XCA/LaunchBackground.colorset"
  cp "$ICON_SRC" "$XCA/AppIcon.appiconset/icon-1024.png"
  # 启动屏底色（iOS 14+ 的 UILaunchScreen / UIColorName 方案）
  # 走 actool 这条已经验证可靠的链，不依赖行为不稳定的 ibtool
  cat > "$XCA/LaunchBackground.colorset/Contents.json" <<'JSON'
{
  "colors" : [
    {
      "color" : {
        "color-space" : "srgb",
        "components" : {
          "alpha" : "1.000",
          "blue" : "0.973",
          "green" : "0.961",
          "red" : "1.000"
        }
      },
      "idiom" : "universal"
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  cat > "$XCA/AppIcon.appiconset/Contents.json" <<'JSON'
{
  "images" : [
    {
      "filename" : "icon-1024.png",
      "idiom" : "universal",
      "platform" : "ios",
      "size" : "1024x1024"
    }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  cat > "$XCA/Contents.json" <<'JSON'
{ "info" : { "author" : "xcode", "version" : 1 } }
JSON

  mkdir -p "$BUILD_DIR/actool-out"
  # --output-partial-info-plist 是必需的，否则 actool 报 warning 并拒绝编译图标
  if xcrun actool --compile "$BUILD_DIR/actool-out" \
       --platform iphoneos \
       --minimum-deployment-target "$DEPLOY_TARGET" \
       --target-device iphone \
       --app-icon AppIcon \
       --output-partial-info-plist "$BUILD_DIR/actool-out/partial.plist" \
       --output-format human-readable-text \
       "$XCA" 2> "$BUILD_DIR/actool.log"; then
    if [ -f "$BUILD_DIR/actool-out/Assets.car" ]; then
      # actool 是整包编译 xcassets 的，退出码 0 即表示里面的颜色集也编进了 Assets.car
      LAUNCH_COLOR_OK=1
      log "图标与启动屏底色编译成功（Assets.car）"
    fi
  fi
  if [ "$LAUNCH_COLOR_OK" != "1" ]; then
    log "actool 失败（详见 actool.log），退回松散 PNG 图标"
    tail -10 "$BUILD_DIR/actool.log" >&2
  fi
else
  log "警告：找不到图标源文件 $ICON_SRC"
fi

# --------------------------------------------------------------------------
# 4. 组装 .app bundle
# --------------------------------------------------------------------------
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE"

cp "$BUILD_DIR/$APP_NAME" "$APP_BUNDLE/$APP_NAME"

# 编译好的资源（图标 + 启动屏底色）
if [ -f "$BUILD_DIR/actool-out/Assets.car" ]; then
  cp "$BUILD_DIR/actool-out/Assets.car" "$APP_BUNDLE/Assets.car"
  ICON_OK=1
fi
# 松散 PNG 兜底（兼容不同安装器 / 老系统）
if [ -f "$ICON_SRC" ]; then
  sips -s format png -Z 120 "$ICON_SRC" --out "$APP_BUNDLE/AppIcon60x60@2x.png" >/dev/null 2>&1
  sips -s format png -Z 180 "$ICON_SRC" --out "$APP_BUNDLE/AppIcon60x60@3x.png" >/dev/null 2>&1
fi

# 启动画面：优先 storyboard（用 ditto 保留 bundle 结构）
if [ "$LAUNCH_OK" = "1" ] && [ -d "$LAUNCH_DIR/LaunchScreen.storyboardc" ]; then
  ditto "$LAUNCH_DIR/LaunchScreen.storyboardc" "$APP_BUNDLE/LaunchScreen.storyboardc"
  [ -d "$APP_BUNDLE/LaunchScreen.storyboardc" ] || fail "storyboardc 拷不进 bundle"
  log "启动画面已打进 bundle"
else
  LAUNCH_OK=0
  log "无启动画面 storyboard，改用 UILaunchScreen 字典方案（iOS 14+ 原生支持）"
fi

# 隐私清单（iOS 17+ 规范；侧载不强制，但装上更干净，也避免某些安装器告警）
if [ -f "$SRC_DIR/PrivacyInfo.xcprivacy" ]; then
  cp "$SRC_DIR/PrivacyInfo.xcprivacy" "$APP_BUNDLE/PrivacyInfo.xcprivacy"
  log "隐私清单已打包"
fi

# Info.plist：写入真实版本号 / bundle id / 启动方式
python3 - "$SRC_DIR/Info.plist" "$APP_BUNDLE/Info.plist" "$VERSION" "$BUNDLE_ID" "$APP_NAME" "$LAUNCH_OK" "$SDK_VER" "$LAUNCH_COLOR_OK" <<'PY'
import plistlib, sys
src, dst, version, bundle_id, exe, launch_ok, sdk_ver, color_ok = sys.argv[1:9]
with open(src, 'rb') as f:
    plist = plistlib.load(f)
plist['CFBundleShortVersionString'] = version
plist['CFBundleVersion'] = version.replace('.', '')
plist['CFBundleIdentifier'] = bundle_id
plist['CFBundleExecutable'] = exe
# 写入真实 SDK 标识（原来写死 iphoneos17.0，在 Xcode 26 上是错的）
if sdk_ver:
    plist['DTSDKName'] = 'iphoneos' + sdk_ver
# 启动屏：优先 storyboard（必须真的产出了 storyboardc 才敢声明），
# 否则走 iOS 14+ 官方 UILaunchScreen 字典；底色资源在时带上 UIColorName。
plist.pop('UILaunchStoryboardName', None)
if launch_ok == '1':
    plist['UILaunchStoryboardName'] = 'LaunchScreen'
    plist.pop('UILaunchScreen', None)
else:
    plist['UILaunchScreen'] = {'UIColorName': 'LaunchBackground'} if color_ok == '1' else {}
with open(dst, 'wb') as f:
    plistlib.dump(plist, f)
print('[build-ios] Info.plist 已生成：版本', version, '| bundle', bundle_id,
      '| SDK', sdk_ver, '| 启动屏', 'storyboard' if launch_ok == '1'
      else ('UILaunchScreen+底色' if color_ok == '1' else 'UILaunchScreen 空字典'))
PY

# --------------------------------------------------------------------------
# 5. 校验 bundle
# --------------------------------------------------------------------------
log "=== bundle 校验 ==="
for KEY in CFBundleIdentifier CFBundleExecutable CFBundleDisplayName CFBundleShortVersionString MinimumOSVersion; do
  VAL=$(/usr/libexec/PlistBuddy -c "Print :$KEY" "$APP_BUNDLE/Info.plist" 2>/dev/null || echo "(缺失)")
  echo "    $KEY = $VAL"
done
echo "    bundle 内容："
ls -1 "$APP_BUNDLE" | sed 's/^/        /'
echo "    链接的框架："
otool -L "$APP_BUNDLE/$APP_NAME" 2>/dev/null | sed -n '2,10p' | sed 's/^/        /'

# --------------------------------------------------------------------------
# 6. 打包成 IPA
# --------------------------------------------------------------------------
mkdir -p "$(dirname "$IPA_OUT")"
STAGE="$BUILD_DIR/stage"
rm -rf "$STAGE"
mkdir -p "$STAGE/Payload"
# 必须用 ditto 复制 .app bundle —— 它会保留 bundle 结构与符号链接；
# 用 cp -R 会把 .app 当普通目录展开，导致 Payload/Jiuri/ 缺少 ".app" 后缀、
# 主二进制也可能丢失，IPA 结构就废了。
ditto "$APP_BUNDLE" "$STAGE/Payload/$APP_NAME.app"
# 移除可能存在的旧签名，便于后续重新签名
rm -rf "$STAGE/Payload/$APP_NAME.app/_CodeSignature" 2>/dev/null || true
rm -f  "$STAGE/Payload/$APP_NAME.app/embedded.mobileprovision" 2>/dev/null || true

cd "$STAGE"
rm -f "$IPA_OUT"
zip -qry "$IPA_OUT" Payload
cd "$REPO_DIR"

log "=== IPA 生成完成 ==="
ls -la "$IPA_OUT"
echo "    结构："
unzip -l "$IPA_OUT" | head -20 | sed 's/^/        /'

# --------------------------------------------------------------------------
# 7. 硬性断言：IPA 必须包含可执行文件，否则这个包是废的
#    （之前踩过坑：ibtool 清空输出目录把二进制删了，IPA 里只剩图标和 plist，
#      装上去是个空壳。宁可构建失败，也不能产出装不上的包。）
# --------------------------------------------------------------------------
unzip -l "$IPA_OUT" | grep -q "Payload/Jiuri.app/Jiuri" \
  || fail "IPA 里没有主可执行文件 Payload/Jiuri.app/Jiuri —— 包是废的"
unzip -l "$IPA_OUT" | grep -q "Payload/Jiuri.app/Info.plist" \
  || fail "IPA 里没有 Info.plist"

# 启动画面一致性断言：plist 里若声明了 UILaunchStoryboardName，
# bundle 里就必须真的有 LaunchScreen.storyboardc，否则装机后启动白屏。
#
# 注意必须精确匹配 "UILaunchStoryboardName"，
# 不能用宽泛的 "LaunchScreen" —— 否则会误命中 iOS 14+ 的合法键 "UILaunchScreen"。
if unzip -p "$IPA_OUT" "Payload/Jiuri.app/Info.plist" 2>/dev/null \
     | grep -aq "UILaunchStoryboardName"; then
  unzip -l "$IPA_OUT" | grep -q "Payload/Jiuri.app/LaunchScreen.storyboardc" \
    || fail "plist 声明了启动画面 storyboard，但 IPA 里没有 LaunchScreen.storyboardc —— 装上会白屏"
  echo "    ✓ 启动画面 storyboardc 存在且与 plist 声明一致"
else
  echo "    ✓ 未声明 storyboard 启动画面（走 UILaunchScreen 字典方案，iOS 14+ 原生支持）"
fi

# 校验二进制确实是 arm64 设备程序
unzip -p "$IPA_OUT" "Payload/Jiuri.app/Jiuri" > "$BUILD_DIR/_bin_check" 2>/dev/null || true
BIN_TYPE="$(file "$BUILD_DIR/_bin_check" 2>/dev/null || echo '未知')"
echo "    主二进制类型：$BIN_TYPE"
case "$BIN_TYPE" in
  *arm64*) echo "    ✓ 架构正确（arm64 设备程序）" ;;
  *) fail "主二进制架构异常：$BIN_TYPE" ;;
esac
rm -f "$BUILD_DIR/_bin_check"

log "IPA 自检全部通过 ✓"

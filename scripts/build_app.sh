#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_PKG_DIR="$ROOT_DIR/app"
# 发布版会指定别的输出目录，免得覆盖自己在用的版本
DIST_DIR="${NEKO_DIST_DIR:-$ROOT_DIR/dist}"
APP_NAME="GeminiNekoPet"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONFIG="release"

if [[ "${1:-}" == "--debug" ]]; then
  CONFIG="debug"
elif [[ "${1:-}" == "--release" ]]; then
  CONFIG="release"
elif [[ -n "${BUILD_CONFIG:-}" ]]; then
  CONFIG="$BUILD_CONFIG"
fi

echo "[build_app] 构建 Swift 可执行文件 ($CONFIG)..."
swift build --package-path "$APP_PKG_DIR" -c "$CONFIG" --product "$APP_NAME"

BIN_DIR="$(swift build --package-path "$APP_PKG_DIR" -c "$CONFIG" --show-bin-path)"
BIN_PATH="$BIN_DIR/$APP_NAME"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "[build_app] 错误：未找到可执行文件 $BIN_PATH" >&2
  exit 1
fi

echo "[build_app] 组装原生 .app Bundle: $APP_BUNDLE"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/neko" "$APP_BUNDLE/Contents/Resources/neko_v2" "$APP_BUNDLE/Contents/Resources/tts/cache" "$APP_BUNDLE/Contents/Resources/live2d_web" "$APP_BUNDLE/Contents/Resources/vrm_web"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod 755 "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [[ -d "$ROOT_DIR/assets/neko" ]]; then
  cp "$ROOT_DIR"/assets/neko/*.png "$APP_BUNDLE/Contents/Resources/neko/" 2>/dev/null || true
fi
if [[ -d "$ROOT_DIR/assets/neko_v2" ]]; then
  cp -R "$ROOT_DIR/assets/neko_v2/." "$APP_BUNDLE/Contents/Resources/neko_v2/"
fi
if [[ -d "$ROOT_DIR/tts/cache" ]]; then
  cp "$ROOT_DIR"/tts/cache/*.mp3 "$APP_BUNDLE/Contents/Resources/tts/cache/" 2>/dev/null || true
fi
if [[ -d "$ROOT_DIR/assets/live2d_web" ]]; then
  cp -R "$ROOT_DIR/assets/live2d_web/." "$APP_BUNDLE/Contents/Resources/live2d_web/"
fi
if [[ -d "$ROOT_DIR/assets/vrm_web" ]]; then
  cp -R "$ROOT_DIR/assets/vrm_web/." "$APP_BUNDLE/Contents/Resources/vrm_web/"
fi
# AI 工具接入脚本；启动时会放到数据目录，设置里的「接入」按钮用的就是它
mkdir -p "$APP_BUNDLE/Contents/Resources/connect/scripts"
cp "$ROOT_DIR/scripts/install_claude_hook.sh" "$ROOT_DIR/scripts/install_codex_hook.sh" "$APP_BUNDLE/Contents/Resources/connect/scripts/"
cp -R "$ROOT_DIR/plugin" "$APP_BUNDLE/Contents/Resources/connect/plugin"
cp "$ROOT_DIR/assets/CREDITS.txt" "$APP_BUNDLE/Contents/Resources/CREDITS.txt"

cat > "$APP_BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleDisplayName</key>
    <string>双子猫娘</string>
    <key>CFBundleExecutable</key>
    <string>GeminiNekoPet</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.gemini-neko-pet</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>GeminiNekoPet</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticTermination</key>
    <false/>
    <key>NSSupportsSuddenTermination</key>
    <false/>
</dict>
</plist>
PLIST

plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null

SIGN_IDENTITY="${NEKO_CODESIGN_IDENTITY:-GeminiNekoPet Dev}"
if security find-identity -v -p codesigning 2>/dev/null | grep -Fq "\"$SIGN_IDENTITY\""; then
  echo "[build_app] 使用本地固定自签证书签名 ($SIGN_IDENTITY) 以保持 TCC/Keychain 稳定..."
  if ! codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"; then
    echo "[build_app] 警告：本地证书 '$SIGN_IDENTITY' 签名失败（可能为无 GUI 或未设置分区信任），自动回退 ad-hoc 签名..." >&2
    codesign --force --deep --sign - "$APP_BUNDLE"
  fi
else
  echo "[build_app] 未检测到本地证书 '$SIGN_IDENTITY'，回退 ad-hoc 签名（可运行 ./scripts/setup_dev_cert.sh 固定本地签名身份）..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi
codesign --verify --strict "$APP_BUNDLE"

echo "[build_app] 完成: $APP_BUNDLE"

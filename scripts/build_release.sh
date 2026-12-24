#!/usr/bin/env bash
set -euo pipefail

# 组装给别人用的安装包（dist/release/），不动自己在用的 dist/GeminiNekoPet.app。
# 只带 assets/CREDITS.txt 里写明来源、允许再分发的素材；新增素材先核对授权再加进下面的名单。

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VRM_DIR="$HOME/Library/Application Support/GeminiNekoPet/vrm"
OUT_DIR="$ROOT_DIR/dist/release"
APP="$OUT_DIR/GeminiNekoPet.app"
RES="$APP/Contents/Resources"

MODEL="gemini_tripo.vrm"
ANIMATIONS=(
  idle_loop
  Walk_Loop Jog_Fwd_Loop Crouch_Idle_Loop Crouch_Fwd_Loop Jump_Start Jump_Loop Jump_Land
  Sitting_Enter Sitting_Idle_Loop Sitting_Exit Sitting_Talking_Loop
  Idle_FoldArms_Loop Idle_Talking_Loop Punch_Jab Yes
  Stretch_Yawn Wave_Hello Happy_Cheer
)

mkdir -p "$OUT_DIR"
NEKO_DIST_DIR="$OUT_DIR" NEKO_CODESIGN_IDENTITY="none" "$ROOT_DIR/scripts/build_app.sh" --release

echo "[build_release] 合入另一种芯片的程序，让苹果芯片和 Intel 都能用..."
# WHY-NOT: 不用一次传两个 --arch：那样要装完整 Xcode，只有命令行工具时会失败
BIN="$APP/Contents/MacOS/GeminiNekoPet"
if [[ "$(uname -m)" == "arm64" ]]; then OTHER_ARCH="x86_64"; else OTHER_ARCH="arm64"; fi
OTHER_ARGS=(--package-path "$ROOT_DIR/app" -c release --arch "$OTHER_ARCH" --scratch-path "$ROOT_DIR/app/.build/other-arch")
swift build "${OTHER_ARGS[@]}" --product GeminiNekoPet
lipo -create "$BIN" "$(swift build "${OTHER_ARGS[@]}" --show-bin-path)/GeminiNekoPet" -output "$BIN.universal"
mv "$BIN.universal" "$BIN"
ARCHS=" $(lipo -archs "$BIN") "
if [[ "$ARCHS" != *" arm64 "* || "$ARCHS" != *" x86_64 "* ]]; then
  echo "[build_release] 失败：程序没有同时包含两种芯片（$ARCHS）" >&2
  exit 1
fi

echo "[build_release] 放入可分发的模型与动作..."
mkdir -p "$RES/vrm_bundle/models" "$RES/vrm_bundle/animations"
cp "$VRM_DIR/models/$MODEL" "$RES/vrm_bundle/models/"
for name in "${ANIMATIONS[@]}"; do
  cp "$VRM_DIR/animations/$name.vrma" "$RES/vrm_bundle/animations/"
done

echo "[build_release] 去掉不能分发的预合成语音（会自动改用系统语音）..."
rm -f "$RES"/tts/cache/*.mp3

echo "[build_release] 放入 Claude Code / Codex 接入脚本..."
mkdir -p "$RES/connect/scripts"
cp "$ROOT_DIR/scripts/install_claude_hook.sh" "$ROOT_DIR/scripts/install_codex_hook.sh" "$RES/connect/scripts/"
cp -R "$ROOT_DIR/plugin" "$RES/connect/plugin"

# 调试信息里有本机用户名路径，发给别人前去掉
strip -S -x "$APP/Contents/MacOS/GeminiNekoPet" 2>/dev/null
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
codesign --verify --strict "$APP"

echo "[build_release] 核对包内素材..."
VRM_COUNT="$(find "$APP" -name '*.vrm' | wc -l | tr -d ' ')"
VRMA_COUNT="$(find "$APP" -name '*.vrma' | wc -l | tr -d ' ')"
MP3_COUNT="$(find "$APP" -name '*.mp3' | wc -l | tr -d ' ')"
if [[ "$VRM_COUNT" != 1 || "$VRMA_COUNT" != "${#ANIMATIONS[@]}" || "$MP3_COUNT" != 0 ]]; then
  echo "[build_release] 失败：素材数量不对（模型 $VRM_COUNT，动作 $VRMA_COUNT，语音 $MP3_COUNT）" >&2
  exit 1
fi
if grep -rqF "$HOME" "$APP"; then
  echo "[build_release] 失败：安装包里含有本机个人路径：" >&2
  grep -rlF "$HOME" "$APP" >&2
  exit 1
fi

cp "$ROOT_DIR/assets/RELEASE_README.txt" "$OUT_DIR/先看我.txt"
cp "$ROOT_DIR/assets/CREDITS.txt" "$OUT_DIR/致谢与许可.txt"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
ZIP="$OUT_DIR/双子猫娘-$VERSION-mac.zip"
STAGE="$(mktemp -d)/双子猫娘"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/双子猫娘.app"
cp "$OUT_DIR/先看我.txt" "$OUT_DIR/致谢与许可.txt" "$STAGE/"
ditto -c -k --keepParent "$STAGE" "$ZIP"

echo "[build_release] 完成: $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))"

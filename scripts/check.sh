#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUN_RENDER_SMOKE=0
BUILD_ARGS=()
for arg in "$@"; do
  case "$arg" in
    --render) RUN_RENDER_SMOKE=1 ;;
    --debug) BUILD_ARGS=(--debug) ;;
    --release) BUILD_ARGS=(--release) ;;
  esac
done

echo "[check] 1/6 检查 Shell 与 JS 脚本语法..."
for script in "$ROOT_DIR"/scripts/*.sh; do
  bash -n "$script"
done
for cmd_script in "$ROOT_DIR"/*.command; do
  if [[ -f "$cmd_script" ]]; then
    bash -n "$cmd_script"
  fi
done
if [[ -d "$ROOT_DIR/plugin/hooks" ]]; then
  for hook_script in "$ROOT_DIR"/plugin/hooks/*.sh; do
    sh -n "$hook_script"
  done
fi
if command -v node >/dev/null 2>&1; then
  for vrm_js in "$ROOT_DIR"/assets/vrm_web/*.js; do
    node --check "$vrm_js"
  done
fi

echo "[check] 2/6 校验 LaunchAgent 模板与架构红线..."
PLIST_TEMPLATE="$ROOT_DIR/launchd/io.github.gemini-neko-pet.plist.template"
plutil -lint "$PLIST_TEMPLATE" >/dev/null
if ! grep -q "<key>SuccessfulExit</key>" "$PLIST_TEMPLATE" || ! grep -A1 "<key>SuccessfulExit</key>" "$PLIST_TEMPLATE" | grep -q "<false/>"; then
  echo "[check] 失败：LaunchAgent 模板必须设置 KeepAlive.SuccessfulExit = false" >&2
  exit 1
fi
if grep -rn "127\.0\.0\.1" "$ROOT_DIR/app/Sources" >/dev/null 2>&1; then
  echo "[check] 失败：禁止监听或硬编码未鉴权 TCP 127.0.0.1" >&2
  exit 1
fi
if ! grep -rn "nonactivatingPanel" "$ROOT_DIR/app/Sources/GeminiNekoPet" >/dev/null 2>&1; then
  echo "[check] 失败：主悬浮窗 NSPanel 必须传入 .nonactivatingPanel" >&2
  exit 1
fi
if find "$ROOT_DIR/assets" "$ROOT_DIR/app" -name "live2dcubismcore*.js" 2>/dev/null | grep -q .; then
  echo "[check] 失败：禁止将闭源 live2dcubismcore.min.js 放入代码仓库（应放本地 Application Support 目录）" >&2
  exit 1
fi
if find "$ROOT_DIR/assets" "$ROOT_DIR/app" \( -name "*.vrm" -o -name "*.vrma" -o -name "*.glb" \) 2>/dev/null | grep -q .; then
  echo "[check] 失败：禁止将大体积 .vrm / .vrma / .glb 资产放入代码仓库（应放本地 Application Support/GeminiNekoPet/vrm/）" >&2
  exit 1
fi
# 校验 build_app.sh 与 plugin/plugin.json 版本号保持一致，防止升版漏改其一
APP_VER="$(awk '/CFBundleShortVersionString/{getline; gsub(/.*<string>|<\/string>.*/, ""); print; exit}' "$ROOT_DIR/scripts/build_app.sh")"
PLUGIN_VER="$(/usr/bin/plutil -extract version raw -o - "$ROOT_DIR/plugin/plugin.json" 2>/dev/null || true)"
if [[ -z "$APP_VER" || "$APP_VER" != "$PLUGIN_VER" ]]; then
  echo "[check] 失败：build_app.sh 版本号（${APP_VER:-空}）与 plugin/plugin.json（${PLUGIN_VER:-空}）不一致" >&2
  exit 1
fi
# 守住「不聊天绝不联网」红线：URLSession 仅允许出现在 QuickChatService.swift，3D 前端目录不含外链资源
NON_CHAT_NET="$(grep -rl "URLSession" "$ROOT_DIR/app/Sources" | grep -v "QuickChatService\.swift$" || true)"
if [[ -n "$NON_CHAT_NET" ]]; then
  echo "[check] 失败：除 QuickChatService.swift 外禁止引入 URLSession 联网调用：$NON_CHAT_NET" >&2
  exit 1
fi
if grep -rnE "https?://" "$ROOT_DIR/assets/vrm_web" --exclude-dir=vendor >/dev/null 2>&1; then
  echo "[check] 失败：assets/vrm_web 禁止引用远程 http(s) 资源" >&2
  exit 1
fi

echo "[check] 3/6 运行 Swift 编译与单元测试（含并发与压测矩阵）..."
TEST_ARGS=(--package-path "$ROOT_DIR/app")
TESTING_MACROS_LIB="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
if [[ -f "$TESTING_MACROS_LIB" ]]; then
  TEST_ARGS+=(-Xswiftc -load-plugin-library -Xswiftc "$TESTING_MACROS_LIB")
fi
swift test "${TEST_ARGS[@]}"

echo "[check] 4/6 运行 Antigravity Hook 契约与离线兜底端到端测试..."
"$ROOT_DIR/scripts/test_hooks.sh"

echo "[check] 5/6 组装并签名 GeminiNekoPet.app..."
"$ROOT_DIR/scripts/build_app.sh" ${BUILD_ARGS[@]+"${BUILD_ARGS[@]}"}

echo "[check] 6/6 校验 .app Info.plist、立绘与预缓存语音资源完整性..."
LSUI_VAL="$(/usr/libexec/PlistBuddy -c "Print :LSUIElement" "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Info.plist")"
if [[ "$LSUI_VAL" != "true" && "$LSUI_VAL" != "1" ]]; then
  echo "[check] 失败：Info.plist 的 LSUIElement 必须为 true，当前为: $LSUI_VAL" >&2
  exit 1
fi
for cue in done error; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/voice/cues/${cue}.wav" ]]; then
    echo "[check] 失败：.app Bundle 缺少内置提示音 voice/cues/${cue}.wav" >&2
    exit 1
  fi
done
for who in gemini claude gpt; do
  for clip in done_1 done_2 done_3 ask_1 ask_2 error_1 error_2 pat_1 pat_2 sedentary_1; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/voice/${who}/${clip}.mp3" ]]; then
      echo "[check] 失败：.app Bundle 缺少角色语音 voice/${who}/${clip}.mp3" >&2
      exit 1
    fi
  done
done
if find "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/tts" -name '*.mp3' 2>/dev/null | grep -q .; then
  echo "[check] 失败：禁止将旧 edge-tts 语音打进 .app Bundle" >&2
  exit 1
fi
for connect_file in scripts/install_claude_hook.sh scripts/install_codex_hook.sh plugin/hooks.json plugin/hooks/dispatch.sh; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/connect/${connect_file}" ]]; then
    echo "[check] 失败：.app Bundle 缺少 AI 工具接入文件 ${connect_file}" >&2
    exit 1
  fi
done
for vrm_file in index.html vrm_viewer.js vrm_renderer.js vrm_vrma.js vrm_pose.js vrm_arm_ik.js vrm_game_react.js vrm_idle_acts.js vrm_chat_emotion.js vrm_spring_life.js vrm_skirt.js vrm_skirt_hands.js vrm_kimono.js vrm_leg_space.js vrm_drop.js vrm_fx.js vrm_furniture.js vrm_living.js vrm_living_furniture.js vrm_living_textures.js vrm_bedroom.js vrm_bedroom_kit.js vrm_bedroom_textures.js vrm_bedroom_bed.js vrm_bedroom_gaming.js vrm_bedroom_sleep.js vrm_pajama.js vrm_scene_wipe.js vrm_room.js vrm_emote_fx.js vendor/three.module.min.js vendor/three-vrm.module.min.js vendor/three-vrm-animation.module.min.js vendor/loaders/GLTFLoader.js vendor/utils/BufferGeometryUtils.js; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/vrm_web/${vrm_file}" ]]; then
    echo "[check] 失败：.app Bundle 缺少离线 VRM 前端资源 ${vrm_file}" >&2
    exit 1
  fi
done

for who in gemini claude gpt; do
  for state in idle blink working thinking celebrating apologizing waiting headpat sleepy dragged special special2 special3 moon swing ready leap catch; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${who}/${state}.webp" ]]; then
      echo "[check] 失败：.app Bundle 缺少简洁模式素材 neko_v2/${who}/${state}.webp" >&2
      exit 1
    fi
  done
done

for who in gemini claude gpt; do
  for state in idle working thinking celebrating apologizing waiting headpat sleepy dragged special special2 special3 moon swing catch; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${who}/anim/${state}.mov" ]]; then
      echo "[check] 失败：.app Bundle 缺少 Q 版动画 neko_v2/${who}/anim/${state}.mov" >&2
      exit 1
    fi
  done
done

for skin in gemini_daily claude_daily gpt_daily; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/skins/${skin}.png" ]]; then
    echo "[check] 失败：.app Bundle 缺少选皮肤用的图 neko_v2/skins/${skin}.png" >&2
    exit 1
  fi
done
for file in toy_feather gemini/chase/run00 gemini/chase/run19 gemini/chase/stand gemini/chase/leap gemini/chase/grab gemini/chase/proud claude/chase/walk00 claude/chase/walk25 claude/chase/side claude/chase/touch claude/chase/take claude/chase/bookmark gpt/chase/glide00 gpt/chase/glide19 gpt/chase/side gpt/chase/reach gpt/chase/settle3 gpt/chase/hold; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${file}.webp" ]]; then
    echo "[check] 失败：.app Bundle 缺少追玩具素材 neko_v2/${file}.webp" >&2
    exit 1
  fi
done
if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/coming/silhouette.png" ]]; then
  echo "[check] 失败：.app Bundle 缺少选角色用的人影图 neko_v2/coming/silhouette.png" >&2
  exit 1
fi

if [[ "$RUN_RENDER_SMOKE" -eq 1 ]]; then
  echo "[check] + 渲染层冒烟回归（3D VRM 防叠模/防拧头/休眠/客厅卧室/灯光）..."
  swift "$ROOT_DIR/scripts/smoke_render.swift"
fi

echo "[check] 全部门禁检查通过！"

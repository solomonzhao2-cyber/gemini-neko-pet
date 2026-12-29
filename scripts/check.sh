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
  node --check "$ROOT_DIR/assets/live2d_web/viewer.js"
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
for sprite in idle thinking coding celebrating apologizing; do
  if [[ ! -f "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko/${sprite}.png" ]]; then
    echo "[check] 失败：.app Bundle 缺少透明立绘资源 ${sprite}.png" >&2
    exit 1
  fi
done
for clip in stop_ok stop_error approval_wait headpat_1 headpat_2 sedentary; do
  # 公开仓库不带预合成语音（不能再分发），运行时自动改用系统语音
  [[ -d "$ROOT_DIR/tts/cache" ]] || break
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/tts/cache/${clip}.mp3" ]]; then
    echo "[check] 失败：.app Bundle 缺少预缓存语音 ${clip}.mp3" >&2
    exit 1
  fi
done
for connect_file in scripts/install_claude_hook.sh scripts/install_codex_hook.sh plugin/hooks.json plugin/hooks/dispatch.sh; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/connect/${connect_file}" ]]; then
    echo "[check] 失败：.app Bundle 缺少 AI 工具接入文件 ${connect_file}" >&2
    exit 1
  fi
done
for web_file in index.html viewer.js vendor/pixi.min.js vendor/pixi-live2d-display.min.js vendor/pixi-live2d-display-cubism4.min.js; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/live2d_web/${web_file}" ]]; then
    echo "[check] 失败：.app Bundle 缺少离线 Live2D 前端资源 ${web_file}" >&2
    exit 1
  fi
done
for vrm_file in index.html vrm_viewer.js vrm_renderer.js vrm_vrma.js vrm_pose.js vrm_arm_ik.js vrm_idle_acts.js vrm_chat_emotion.js vrm_spring_life.js vrm_skirt.js vrm_skirt_hands.js vrm_kimono.js vrm_leg_space.js vrm_drop.js vrm_fx.js vrm_furniture.js vrm_living.js vrm_living_furniture.js vrm_living_textures.js vrm_bedroom.js vrm_bedroom_kit.js vrm_bedroom_textures.js vrm_bedroom_bed.js vrm_bedroom_gaming.js vrm_bedroom_sleep.js vrm_pajama.js vrm_scene_wipe.js vrm_room.js vrm_emote_fx.js furniture/manifest.json vendor/three.module.min.js vendor/three-vrm.module.min.js vendor/three-vrm-animation.module.min.js vendor/loaders/GLTFLoader.js vendor/utils/BufferGeometryUtils.js; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/vrm_web/${vrm_file}" ]]; then
    echo "[check] 失败：.app Bundle 缺少离线 VRM 前端资源 ${vrm_file}" >&2
    exit 1
  fi
done
for stage in kitten maiden mature; do
  for state in idle blink blink_half talk talk_small headpat thinking working coding_2 celebrating apologizing walk_1 walk_2 dragged sleepy; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${stage}/${state}.png" ]]; then
      echo "[check] 失败：.app Bundle 缺少三阶成长素材 neko_v2/${stage}/${state}.png" >&2
      exit 1
    fi
  done
done

for who in gemini claude gpt; do
  for state in idle blink working thinking celebrating apologizing waiting headpat sleepy dragged special special2 special3; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${who}/${state}.png" ]]; then
      echo "[check] 失败：.app Bundle 缺少简洁模式素材 neko_v2/${who}/${state}.png" >&2
      exit 1
    fi
  done
done

for who in gemini claude gpt; do
  for state in idle working thinking celebrating apologizing waiting headpat sleepy dragged special special2 special3; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${who}/anim/${state}.mov" ]]; then
      echo "[check] 失败：.app Bundle 缺少 Q 版动画 neko_v2/${who}/anim/${state}.mov" >&2
      exit 1
    fi
  done
done

if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/coming/silhouette.png" ]]; then
  echo "[check] 失败：.app Bundle 缺少选角色用的人影图 neko_v2/coming/silhouette.png" >&2
  exit 1
fi

if [[ "$RUN_RENDER_SMOKE" -eq 1 ]]; then
  echo "[check] + 渲染层冒烟回归（3D VRM 防叠模/防拧头/休眠 + Live2D 防叠模/停帧）..."
  swift "$ROOT_DIR/scripts/smoke_render.swift"
fi

echo "[check] 全部门禁检查通过！"

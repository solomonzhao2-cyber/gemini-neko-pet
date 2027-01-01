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
# 机械守卫：防止 bash 3.2 在非 UTF-8 locale 下把紧跟中文标点的裸 $VAR 解析为非法变量名
python3 - "$ROOT_DIR" <<'PY'
import pathlib, re, sys
root = pathlib.Path(sys.argv[1])
pat = re.compile(r'(?<!\\)\$[A-Za-z_][A-Za-z0-9_]*[^\x00-\x7f]')
hits = []
for p in sorted(list((root / "scripts").glob("*.sh")) + list((root / "plugin/hooks").glob("*.sh"))):
    for i, line in enumerate(p.read_text(encoding="utf-8").splitlines(), 1):
        if line.lstrip().startswith("#"):
            continue
        if pat.search(line):
            hits.append(f"{p.relative_to(root)}:{i}: {line.strip()}")
if hits:
    print("[check] 失败：检测到裸 $VAR 紧跟中文/非 ASCII 字符（bash 3.2 必须改用 ${VAR}）：", file=sys.stderr)
    for h in hits:
        print(f"  {h}", file=sys.stderr)
    sys.exit(1)
PY
if command -v node >/dev/null 2>&1; then
  NODE_MAJOR="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo 0)"
  if [[ "$NODE_MAJOR" -lt 22 ]]; then
    if [[ "${CI:-}" == "true" ]]; then
      echo "[check] 失败：CI 环境要求 Node >= 22（当前 v${NODE_MAJOR}）" >&2
      exit 1
    fi
    echo "[check] 警告：检测到 Node v${NODE_MAJOR}（低于 22，node --check 可能无法直接识别无 package.json 的 ES Module，且跳过 3D JS 逻辑单测）" >&2
  fi
  for vrm_js in "$ROOT_DIR"/assets/vrm_web/*.js; do
    node --check "$vrm_js"
  done
  if [[ "$NODE_MAJOR" -ge 22 ]]; then
    node --test "$ROOT_DIR/scripts/test_vrm_logic.mjs"
  fi
elif [[ "${CI:-}" == "true" ]]; then
  echo "[check] 失败：CI 环境缺少 node，无法执行 assets/vrm_web/*.js 语法与逻辑检查" >&2
  exit 1
fi
python3 - "$ROOT_DIR/assets/vrm_web" <<'PY'
import pathlib, re, sys
from collections import deque

root = pathlib.Path(sys.argv[1]).resolve()
js_files = sorted(p.name for p in root.glob("*.js") if p.is_file())
assert "vrm_viewer.js" in js_files, "缺少 3D 入口 vrm_viewer.js"

def strip_comments(src: str) -> str:
    out = []
    i, n = 0, len(src)
    state = "code"
    while i < n:
        ch = src[i]
        nxt = src[i + 1] if i + 1 < n else ""
        if state == "code":
            if ch == "/" and nxt == "/":
                state = "line_comment"
                i += 2
                continue
            if ch == "/" and nxt == "*":
                state = "block_comment"
                i += 2
                continue
            if ch in ("'", '"', "`"):
                state = ch
            out.append(ch)
            i += 1
        elif state == "line_comment":
            if ch == "\n":
                out.append("\n")
                state = "code"
            i += 1
        elif state == "block_comment":
            if ch == "*" and nxt == "/":
                out.append(" ")
                state = "code"
                i += 2
            else:
                if ch == "\n":
                    out.append("\n")
                i += 1
        else:
            out.append(ch)
            if ch == "\\" and i + 1 < n:
                out.append(src[i + 1])
                i += 2
                continue
            if ch == state:
                state = "code"
            i += 1
    return "".join(out)

def resolve_rel(from_name: str, spec: str) -> str:
    target = (root / from_name).parent.joinpath(spec).resolve()
    try:
        rel = target.relative_to(root)
    except ValueError:
        raise AssertionError(f"{from_name} 引用越界路径: {spec}")
    if not target.is_file():
        raise AssertionError(f"{from_name} 引用的模块不存在: {spec}")
    return rel.as_posix()

def parse_specifiers(block: str):
    items = []
    for part in block.split(","):
        part = part.strip()
        if not part:
            continue
        m = re.match(r"^([A-Za-z_$][\w$]*)\s+as\s+([A-Za-z_$][\w$]*)$", part)
        if m:
            items.append((m.group(1), m.group(2)))
        else:
            m2 = re.match(r"^([A-Za-z_$][\w$]*)$", part)
            if m2:
                items.append((m2.group(1), m2.group(1)))
    return items

cleaned = {name: strip_comments((root / name).read_text(encoding="utf-8")) for name in js_files}
deps = {name: set() for name in js_files}
direct_exports = {name: set() for name in js_files}
reexports = {name: [] for name in js_files}
star_reexports = {name: [] for name in js_files}
named_imports = {name: [] for name in js_files}

re_named_import = re.compile(r"\bimport\s*\{([^}]*)\}\s*from\s*['\"](\.\.?/[^'\"]+)['\"]", re.S)
re_default_and_named = re.compile(r"\bimport\s+[A-Za-z_$][\w$]*\s*,\s*\{([^}]*)\}\s*from\s*['\"](\.\.?/[^'\"]+)['\"]", re.S)
re_any_from = re.compile(r"\b(?:import|export)\b[^;]*?\bfrom\s*['\"](\.\.?/[^'\"]+)['\"]", re.S)
re_side_import = re.compile(r"\bimport\s*['\"](\.\.?/[^'\"]+)['\"]")
re_dyn_import = re.compile(r"\bimport\s*\(\s*['\"](\.\.?/[^'\"]+)['\"]\s*\)")
re_decl_export = re.compile(r"\bexport\s+(?:async\s+)?(?:function\*?|class|const|let|var)\s+([A-Za-z_$][\w$]*)")
re_list_export = re.compile(r"\bexport\s*\{([^}]*)\}(?!\s*from\b)", re.S)
re_reexport_named = re.compile(r"\bexport\s*\{([^}]*)\}\s*from\s*['\"](\.\.?/[^'\"]+)['\"]", re.S)
re_reexport_star = re.compile(r"\bexport\s*\*\s*from\s*['\"](\.\.?/[^'\"]+)['\"]")

for name, code in cleaned.items():
    for rx in (re_any_from, re_side_import, re_dyn_import):
        for m in rx.finditer(code):
            rel = resolve_rel(name, m.group(1))
            if "/" not in rel and rel.endswith(".js"):
                deps[name].add(rel)
    for m in re_decl_export.finditer(code):
        direct_exports[name].add(m.group(1))
    if re.search(r"\bexport\s+default\b", code):
        direct_exports[name].add("default")
    for m in re_list_export.finditer(code):
        for _, exported in parse_specifiers(m.group(1)):
            direct_exports[name].add(exported)
    for m in re_reexport_named.finditer(code):
        rel = resolve_rel(name, m.group(2))
        if "/" not in rel:
            deps[name].add(rel)
            reexports[name].append((rel, parse_specifiers(m.group(1))))
    for m in re_reexport_star.finditer(code):
        rel = resolve_rel(name, m.group(1))
        if "/" not in rel:
            deps[name].add(rel)
            star_reexports[name].append(rel)
    for rx in (re_named_import, re_default_and_named):
        for m in rx.finditer(code):
            rel = resolve_rel(name, m.group(2))
            if "/" not in rel:
                deps[name].add(rel)
                named_imports[name].append((rel, parse_specifiers(m.group(1))))

# 计算传递导出集合并核对重导出与命名导入符号
exports_map = {name: set(direct_exports[name]) for name in js_files}
changed = True
while changed:
    changed = False
    for name in js_files:
        for target, pairs in reexports[name]:
            for src_sym, out_sym in pairs:
                if src_sym in exports_map[target] and out_sym not in exports_map[name]:
                    exports_map[name].add(out_sym)
                    changed = True
        for target in star_reexports[name]:
            before = len(exports_map[name])
            exports_map[name].update(s for s in exports_map[target] if s != "default")
            if len(exports_map[name]) != before:
                changed = True

errors = []
for name in js_files:
    for target, pairs in reexports[name]:
        for src_sym, _ in pairs:
            if src_sym not in exports_map[target]:
                errors.append(f"{name} 重导出的符号 {src_sym} 不存在于 {target}")
    for target, pairs in named_imports[name]:
        for src_sym, _ in pairs:
            if src_sym not in exports_map[target]:
                errors.append(f"{name} 导入的符号 {src_sym} 未由 {target} 导出")

# 从入口 vrm_viewer.js 做依赖图可达性检查，防止拆分残留孤儿 .js 文件
visited = {"vrm_viewer.js"}
q = deque(["vrm_viewer.js"])
while q:
    cur = q.popleft()
    for nxt in deps[cur]:
        if nxt not in visited:
            visited.add(nxt)
            q.append(nxt)
orphans = sorted(set(js_files) - visited)
if orphans:
    errors.append(f"存在未从 vrm_viewer.js 引用的孤儿 3D JS 文件: {', '.join(orphans)}")

if errors:
    for e in errors:
        print(f"[check] ESM 校验失败：{e}", file=sys.stderr)
    sys.exit(1)
PY

echo "[check] 2/6 校验架构红线与版本一致性..."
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
DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
SWIFT_BIN="$(command -v swift 2>/dev/null || true)"
TESTING_MACROS_LIB="${DEV_DIR%/}/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib"
# WHY-NOT: 仅在纯 CLT 环境且走系统 /usr/bin/swift、未指定自定义 TOOLCHAINS 时手动加载 TestingMacros；
# GitHub macOS Runner 默认走完整 Xcode，强插 CLT 插件会导致编译器版本 ABI 冲突。
if [[ "$DEV_DIR" == /Library/Developer/CommandLineTools* && "$SWIFT_BIN" == "/usr/bin/swift" && -z "${TOOLCHAINS:-}" && -f "$TESTING_MACROS_LIB" ]]; then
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
for who in gemini claude gpt deepseek; do
  for clip in done_1 done_2 done_3 ask_1 ask_2 error_1 error_2 pat_1 pat_2 sedentary_1 special special2 special3; do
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
for vrm_file in index.html vrm_viewer.js vendor/three.module.min.js vendor/three-vrm.module.min.js vendor/three-vrm-animation.module.min.js vendor/loaders/GLTFLoader.js vendor/utils/BufferGeometryUtils.js textures/window_day.jpg textures/window_sunset.jpg textures/window_night.jpg textures/wall_poster.jpg; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/vrm_web/${vrm_file}" ]]; then
    echo "[check] 失败：.app Bundle 缺少离线 VRM 前端资源 ${vrm_file}" >&2
    exit 1
  fi
done
for src_vrm_js in "$ROOT_DIR"/assets/vrm_web/*.js; do
  js_name="$(basename "$src_vrm_js")"
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/vrm_web/${js_name}" ]]; then
    echo "[check] 失败：.app Bundle 缺少离线 VRM 模块 vrm_web/${js_name}" >&2
    exit 1
  fi
done

for who in gemini claude gpt deepseek; do
  for state in idle blink working thinking celebrating apologizing waiting headpat sleepy dragged special special2 special3 moon swing ready leap catch; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${who}/${state}.webp" ]]; then
      echo "[check] 失败：.app Bundle 缺少简洁模式素材 neko_v2/${who}/${state}.webp" >&2
      exit 1
    fi
  done
done

for who in gemini claude gpt deepseek; do
  for state in idle working thinking celebrating apologizing waiting headpat sleepy dragged special special2 special3 moon swing catch common_stretch common_peek common_hum wake_startle; do
    if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${who}/anim/${state}.mov" ]]; then
      echo "[check] 失败：.app Bundle 缺少 Q 版动画 neko_v2/${who}/anim/${state}.mov" >&2
      exit 1
    fi
  done
done
for eat_clip in eat_serve eat_serve_pot eat_refill eat_refill_upgrade eat_refill_pot eat_full; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/deepseek/anim/${eat_clip}.mov" ]]; then
    echo "[check] 失败：.app Bundle 缺少大肥鱼投喂过场动画 neko_v2/deepseek/anim/${eat_clip}.mov" >&2
    exit 1
  fi
done
for fish_clip in fish_serve fish_serve_big fish_refill fish_refill_upgrade fish_refill_big fish_eat fish_eat_big fish_full; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/gemini/anim/${fish_clip}.mov" ]]; then
    echo "[check] 失败：.app Bundle 缺少双子猫娘小鱼干动画 neko_v2/gemini/anim/${fish_clip}.mov" >&2
    exit 1
  fi
done

for skin in gemini_daily claude_daily gpt_daily deepseek_daily; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/skins/${skin}.png" ]]; then
    echo "[check] 失败：.app Bundle 缺少选皮肤用的图 neko_v2/skins/${skin}.png" >&2
    exit 1
  fi
done
for file in toy_feather gemini/chase/run00 gemini/chase/run19 gemini/chase/stand gemini/chase/leap gemini/chase/grab gemini/chase/proud claude/chase/walk00 claude/chase/walk25 claude/chase/side claude/chase/touch claude/chase/take claude/chase/bookmark gpt/chase/glide00 gpt/chase/glide19 gpt/chase/side gpt/chase/reach gpt/chase/settle3 gpt/chase/hold deepseek/chase/walk00 deepseek/chase/walk25 deepseek/chase/front deepseek/think/pace00 deepseek/think/pace19 deepseek/think/side deepseek/think/front; do
  if [[ ! -s "$ROOT_DIR/dist/GeminiNekoPet.app/Contents/Resources/neko_v2/${file}.webp" ]]; then
    echo "[check] 失败：.app Bundle 缺少动画版移动/追玩具素材 neko_v2/${file}.webp" >&2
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

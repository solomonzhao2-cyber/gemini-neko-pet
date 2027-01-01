#!/usr/bin/env bash
set -euo pipefail

# 组装给别人用的安装包（dist/release/），不动自己在用的 dist/GeminiNekoPet.app。
# 只带 assets/CREDITS.txt 里写明来源、允许再分发的素材；新增素材先核对授权再加进下面的名单。

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VRM_DIR="$HOME/Library/Application Support/GeminiNekoPet/vrm"
OUT_DIR="$ROOT_DIR/dist/release"
APP="$OUT_DIR/GeminiNekoPet.app"
RES="$APP/Contents/Resources"
STAGE_ROOT=""

cleanup() {
  if [[ -n "$STAGE_ROOT" && -d "$STAGE_ROOT" ]]; then
    rm -rf "$STAGE_ROOT"
  fi
}
trap cleanup EXIT

MODELS=(gemini_tripo claude_lady gpt_bailong deepseek_whale)
ANIMATIONS=(
  idle_loop
  Walk_Loop Jog_Fwd_Loop Crouch_Idle_Loop Crouch_Fwd_Loop Jump_Start Jump_Loop Jump_Land
  Sitting_Enter Sitting_Idle_Loop Sitting_Exit Sitting_Talking_Loop
  Idle_FoldArms_Loop Idle_Talking_Loop Yes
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

# 校验包内所有 Mach-O 二进制均同时包含 arm64 与 x86_64（排除 file 对通用二进制多打印的 (for architecture ...) 拆行）
while IFS= read -r macho; do
  [[ -f "$macho" ]] || continue
  ARCHS=" $(lipo -archs "$macho") "
  if [[ "$ARCHS" != *" arm64 "* || "$ARCHS" != *" x86_64 "* ]]; then
    echo "[build_release] 失败：Mach-O 文件没有同时包含两种芯片（$macho: ${ARCHS}）" >&2
    exit 1
  fi
done < <(find "$APP" -type f -exec file {} + | awk -F: '/Mach-O/ && $1 !~ /\(for architecture / {print $1}' | sort -u)

echo "[build_release] 放入可分发的模型与动作..."
mkdir -p "$RES/vrm_bundle/models" "$RES/vrm_bundle/animations"
for name in "${MODELS[@]}"; do
  cp "$VRM_DIR/models/$name.vrm" "$RES/vrm_bundle/models/"
done
for name in "${ANIMATIONS[@]}"; do
  cp "$VRM_DIR/animations/$name.vrma" "$RES/vrm_bundle/animations/"
done

echo "[build_release] 确保不含不能分发的旧 edge-tts 语音与未核清和服美术素材..."
rm -rf "$RES/tts"
# 和服的参考图来源没核清，模型不带，选皮肤的图也不带
rm -f "$RES"/neko_v2/skins/gemini_kimono.png

# 调试信息里有本机用户名路径，先移除旧临时签名再 strip，最后统一重签（不静默吞错）
codesign --remove-signature "$BIN" 2>/dev/null || true
strip -S -x "$BIN"
xattr -cr "$APP"
codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "[build_release] 核对包内素材与防泄密门禁..."
VRM_COUNT="$(find "$APP" -name '*.vrm' | wc -l | tr -d ' ')"
VRMA_COUNT="$(find "$APP" -name '*.vrma' | wc -l | tr -d ' ')"
VOICE_MP3_COUNT="$(find "$RES/voice" -name '*.mp3' 2>/dev/null | wc -l | tr -d ' ')"
TOTAL_MP3_COUNT="$(find "$APP" -name '*.mp3' | wc -l | tr -d ' ')"
CUE_WAV_COUNT="$(find "$RES/voice/cues" -name '*.wav' 2>/dev/null | wc -l | tr -d ' ')"
EXPECTED_VOICES=$(( ${#MODELS[@]} * 13 ))
if [[ "$VRM_COUNT" != "${#MODELS[@]}" || "$VRMA_COUNT" != "${#ANIMATIONS[@]}" || "$VOICE_MP3_COUNT" != "$EXPECTED_VOICES" || "$TOTAL_MP3_COUNT" != "$EXPECTED_VOICES" || "$CUE_WAV_COUNT" != 2 ]]; then
  echo "[build_release] 失败：素材数量不对（模型 ${VRM_COUNT}/${#MODELS[@]}，动作 ${VRMA_COUNT}/${#ANIMATIONS[@]}，角色语音 ${VOICE_MP3_COUNT}/${TOTAL_MP3_COUNT} 预期 ${EXPECTED_VOICES}，提示音 ${CUE_WAV_COUNT}/2）" >&2
  exit 1
fi
# 断言不含任何未核清和服美术资产（保留必需的 3D 运行时 JS 模块 vrm_web/vrm_kimono.js）
if find "$APP" -not -path '*/vrm_web/*' -iname '*kimono*' | grep -q .; then
  echo "[build_release] 失败：安装包里发现未核清的和服素材：" >&2
  find "$APP" -not -path '*/vrm_web/*' -iname '*kimono*' >&2
  exit 1
fi
if LC_ALL=C grep -rqaF "$HOME" "$APP"; then
  echo "[build_release] 失败：安装包里含有本机个人路径：" >&2
  LC_ALL=C grep -rlaF "$HOME" "$APP" >&2
  exit 1
fi
# 用历史提交者与当前身份词表扫描（跳过公开仓库账号名，短用户名仅查 /Users/<user> 防压缩二进制误报）
LEAK_FOUND=0
PUBLIC_OWNER="solomonzhao2-cyber"
{
  printf '%s\n' "$(id -un)"
  git -C "$ROOT_DIR" config user.name || true
  git -C "$ROOT_DIR" config user.email || true
  git -C "$ROOT_DIR" log --all --format='%an%n%ae%n%cn%n%ce' 2>/dev/null || true
} | awk 'NF' | sort -u | while IFS= read -r token; do
  case "$token" in
    "$PUBLIC_OWNER"|*"$PUBLIC_OWNER"*) continue ;;
  esac
  if [[ ${#token} -ge 6 ]]; then
    if LC_ALL=C grep -rqaFi -- "$token" "$APP"; then
      echo "[build_release] 失败：安装包内疑似含个人身份信息（长度 ${#token}）：" >&2
      LC_ALL=C grep -rlaFi -- "$token" "$APP" >&2
      exit 1
    fi
  else
    if LC_ALL=C grep -rqaF -- "/Users/$token" "$APP"; then
      echo "[build_release] 失败：安装包内含 /Users/<本机用户名> 路径：" >&2
      LC_ALL=C grep -rlaF -- "/Users/$token" "$APP" >&2
      exit 1
    fi
  fi
done || LEAK_FOUND=1
if [[ "$LEAK_FOUND" != 0 ]]; then
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
if [[ -z "$VERSION" ]]; then
  echo "[build_release] 失败：未能从 Info.plist 读取版本号" >&2
  exit 1
fi
IFS= read -r README_FIRST_LINE < "$ROOT_DIR/assets/RELEASE_README.txt"
if [[ "$README_FIRST_LINE" != 双子猫娘* ]]; then
  echo "[build_release] 失败：assets/RELEASE_README.txt 首行格式异常（${README_FIRST_LINE}）" >&2
  exit 1
fi
{
  printf '双子猫娘 v%s（测试版）\n' "$VERSION"
  /usr/bin/tail -n +2 "$ROOT_DIR/assets/RELEASE_README.txt"
} > "$OUT_DIR/先看我.txt"
IFS= read -r OUT_FIRST_LINE < "$OUT_DIR/先看我.txt"
if [[ "$OUT_FIRST_LINE" != "双子猫娘 v${VERSION}（测试版）" ]]; then
  echo "[build_release] 失败：先看我.txt 版本号注入校验失败（${OUT_FIRST_LINE}）" >&2
  exit 1
fi
cp "$ROOT_DIR/assets/CREDITS.txt" "$OUT_DIR/致谢与许可.txt"
ZIP="$OUT_DIR/双子猫娘-$VERSION-mac.zip"
STAGE_ROOT="$(mktemp -d)"
# WHY-NOT: 顶层目录用纯 ASCII（内部仍保留中文 双子猫娘.app 与 先看我.txt），并用 Python zipfile 写入
# 标准 UTF-8 标志位 (0x0800) 且保留全部 Unix 可执行权限位、剔除 ._* / .DS_Store；
# macOS ditto 打出的 zip 缺少 0x0800 标志位，在跨系统或部分第三方解压工具中会导致中文文件名乱码。
STAGE="$STAGE_ROOT/GeminiNekoPet"
mkdir -p "$STAGE"
ditto --norsrc --noextattr --noqtn --noacl "$APP" "$STAGE/双子猫娘.app"
cp "$OUT_DIR/先看我.txt" "$OUT_DIR/致谢与许可.txt" "$STAGE/"
xattr -cr "$STAGE"
rm -f "$ZIP"
/usr/bin/python3 - "$STAGE_ROOT" "$STAGE" "$ZIP" <<'PY'
import os, pathlib, stat, sys, time, zipfile

stage_root = pathlib.Path(sys.argv[1])
stage_dir = pathlib.Path(sys.argv[2])
zip_path = pathlib.Path(sys.argv[3])

def make_dir_info(rel_posix: str, st: os.stat_result) -> zipfile.ZipInfo:
    zi = zipfile.ZipInfo(rel_posix + "/", time.localtime(st.st_mtime)[:6])
    zi.create_system = 3  # Unix
    zi.external_attr = ((st.st_mode & 0o177777) << 16) | 0x10
    if not zi.filename.isascii():
        zi.flag_bits |= 0x0800
    zi.compress_type = zipfile.ZIP_STORED
    return zi

with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=6) as zf:
    root_rel = stage_dir.relative_to(stage_root).as_posix()
    zf.writestr(make_dir_info(root_rel, stage_dir.lstat()), b"")
    for cur_root, dirnames, filenames in os.walk(stage_dir):
        dirnames[:] = sorted(d for d in dirnames if d != "__MACOSX")
        filenames = sorted(f for f in filenames if f != ".DS_Store" and not f.startswith("._"))
        cur_path = pathlib.Path(cur_root)
        for d in dirnames:
            dp = cur_path / d
            st = dp.lstat()
            if stat.S_ISLNK(st.st_mode):
                raise RuntimeError(f"发布包不允许包含符号链接目录: {dp}")
            zf.writestr(make_dir_info(dp.relative_to(stage_root).as_posix(), st), b"")
        for f in filenames:
            fp = cur_path / f
            st = fp.lstat()
            if stat.S_ISLNK(st.st_mode):
                raise RuntimeError(f"发布包不允许包含符号链接文件: {fp}")
            rel = fp.relative_to(stage_root).as_posix()
            zi = zipfile.ZipInfo(rel, time.localtime(st.st_mtime)[:6])
            zi.create_system = 3  # Unix，确保 unzip 完整还原可执行权限位
            zi.external_attr = (st.st_mode & 0o177777) << 16
            if not zi.filename.isascii():
                zi.flag_bits |= 0x0800
            zi.compress_type = zipfile.ZIP_DEFLATED
            with fp.open("rb") as src:
                zf.writestr(zi, src.read())
PY

echo "[build_release] 校验发布压缩包：零 AppleDouble + UTF-8 标志位 + 第三方 unzip 解压验签与权限..."
APPLEDOUBLE_COUNT="$(zipinfo -1 "$ZIP" | grep -cE '(^|/)\._|^__MACOSX/' || true)"
if [[ "$APPLEDOUBLE_COUNT" != "0" ]]; then
  echo "[build_release] 失败：压缩包中仍夹带 $APPLEDOUBLE_COUNT 个 AppleDouble / __MACOSX 文件！" >&2
  exit 1
fi
/usr/bin/python3 - "$ZIP" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "r") as zf:
    bad = zf.testzip()
    assert bad is None, f"ZIP CRC 损坏: {bad}"
    missing_utf8 = [i.filename for i in zf.infolist() if not i.filename.isascii() and not (i.flag_bits & 0x0800)]
    assert not missing_utf8, f"缺少 UTF-8 标志位 (0x0800): {missing_utf8[:3]}"
    roots = sorted({i.filename.split("/")[0] for i in zf.infolist()})
    assert roots == ["GeminiNekoPet"], f"顶层目录应为纯 ASCII GeminiNekoPet，实际: {roots}"
PY
VERIFY_DIR="$STAGE_ROOT/verify_unzip"
mkdir -p "$VERIFY_DIR"
/usr/bin/unzip -q "$ZIP" -d "$VERIFY_DIR"
UNZIPPED_APP="$VERIFY_DIR/GeminiNekoPet/双子猫娘.app"
codesign --verify --deep --strict "$UNZIPPED_APP"
for exec_rel in \
  "Contents/MacOS/GeminiNekoPet" \
  "Contents/Resources/connect/plugin/hooks/dispatch.sh" \
  "Contents/Resources/connect/scripts/install_claude_hook.sh" \
  "Contents/Resources/connect/scripts/install_codex_hook.sh"; do
  if [[ ! -x "$UNZIPPED_APP/$exec_rel" ]]; then
    echo "[build_release] 失败：unzip 解压后丢失可执行权限：$exec_rel" >&2
    exit 1
  fi
done

echo "[build_release] 完成: $ZIP ($(du -h "$ZIP" | cut -f1 | tr -d ' '))（0 个 ._* 文件，UTF-8 标志位齐全，unzip 验签与权限通过）"

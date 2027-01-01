#!/usr/bin/env bash
set -euo pipefail

# 安全幂等的 AI 工具 Hooks 安装与卸载脚本，默认接 Claude Code；其他家配置结构相同，可用 --tool 或 NEKO_HOOK_TOOL 指定
# （claude / codex / workbuddy / trae / codebuddy / qoder / qoder-cn）
# 特点：
# 1) 默认 --dry-run，仅打印变更预览，绝不触碰目标配置文件；
# 2) --apply / --uninstall 实际落盘前校验合法 JSON、拒绝只读锁与失效软链、带时间戳备份原文件并 0600 原子替换；
# 3) 精准按本仓库 dispatch.sh 路径识别幂等更新/卸载，完整保留用户其他 hooks 与设置。

SCRIPT_DIR="$(cd "$(/usr/bin/dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
DISPATCH_SCRIPT="$ROOT_DIR/plugin/hooks/dispatch.sh"
INVOKED_PATH="${NEKO_INVOKED_AS:-$0}"
SCRIPT_NAME="$(/usr/bin/basename "$INVOKED_PATH")"
TOOL="${NEKO_HOOK_TOOL:-claude}"
SETTINGS_PATH=""
EXPLICIT_SETTINGS=0
CREATE_DIR=0
MODE="install"
EXPLICIT_APPLY=0
EXPLICIT_UNINSTALL=0
EXPLICIT_DRY_RUN=0
SHOW_HELP=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --dry-run)
      EXPLICIT_DRY_RUN=1
      shift
      ;;
    --apply)
      MODE="install"
      EXPLICIT_APPLY=1
      shift
      ;;
    --uninstall)
      MODE="uninstall"
      EXPLICIT_UNINSTALL=1
      shift
      ;;
    --tool)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "[install_hook] 错误：--tool 需要指定工具名（claude/codex/workbuddy/trae/codebuddy/qoder/qoder-cn）" >&2
        exit 2
      fi
      TOOL="$2"
      shift 2
      ;;
    --tool=*)
      TOOL="${1#--tool=}"
      if [[ -z "$TOOL" ]]; then
        echo "[install_hook] 错误：--tool 不能为空（claude/codex/workbuddy/trae/codebuddy/qoder/qoder-cn）" >&2
        exit 2
      fi
      shift
      ;;
    --settings)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "[install_hook] 错误：--settings 需要指定文件路径" >&2
        exit 2
      fi
      SETTINGS_PATH="$2"
      EXPLICIT_SETTINGS=1
      shift 2
      ;;
    --settings=*)
      SETTINGS_PATH="${1#--settings=}"
      if [[ -z "$SETTINGS_PATH" ]]; then
        echo "[install_hook] 错误：--settings 不能为空" >&2
        exit 2
      fi
      EXPLICIT_SETTINGS=1
      shift
      ;;
    --create-dir)
      CREATE_DIR=1
      shift
      ;;
    -h|--help)
      SHOW_HELP=1
      shift
      ;;
    *)
      echo "[install_hook] 未知参数：$1（使用 --help 查看用法）" >&2
      exit 2
      ;;
  esac
done

# 清洗 CODEX_HOME 首尾空白与尾随斜杠（置于 case "$TOOL" in 之前，保持下方单行表格式供单测静态校验）
if [[ -n "${CODEX_HOME+x}" ]]; then
  _ch="$CODEX_HOME"
  _lead="${_ch%%[![:space:]]*}"; _ch="${_ch#"$_lead"}"
  _trail="${_ch##*[![:space:]]}"; _ch="${_ch%"$_trail"}"
  if [[ -z "$_ch" ]]; then
    unset CODEX_HOME
  else
    while [[ "$_ch" != "/" && "$_ch" == */ ]]; do _ch="${_ch%/}"; done
    CODEX_HOME="$_ch"
  fi
fi

TAG="install_${TOOL}_hook"
# WHY-NOT: 保持以下 case "$TOOL" in ... DEFAULT_SETTINGS="..." 单行格式，单测 AgentConnectorTests 会逐行校验前后端路径一致。
case "$TOOL" in
  claude) TOOL_NAME="Claude Code"; DEFAULT_SETTINGS="$HOME/.claude/settings.json" ;;
  codex) TOOL_NAME="Codex"; DEFAULT_SETTINGS="${CODEX_HOME:-$HOME/.codex}/hooks.json" ;;
  workbuddy) TOOL_NAME="WorkBuddy"; DEFAULT_SETTINGS="$HOME/.workbuddy/settings.json" ;;
  trae) TOOL_NAME="Trae 国内版"; DEFAULT_SETTINGS="$HOME/.trae-cn/hooks.json" ;;
  codebuddy) TOOL_NAME="CodeBuddy"; DEFAULT_SETTINGS="$HOME/.codebuddy/settings.json" ;;
  qoder) TOOL_NAME="Qoder"; DEFAULT_SETTINGS="$HOME/.qoder/settings.json" ;;
  qoder-cn) TOOL_NAME="Qoder 国内版"; DEFAULT_SETTINGS="$HOME/.qoder-cn/settings.json" ;;
  *) echo "[install_hook] 错误：不认识的工具 ${TOOL}（可选：claude / codex / workbuddy / trae / codebuddy / qoder / qoder-cn）" >&2; exit 2 ;;
esac

if [[ "$DEFAULT_SETTINGS" == "//hooks.json" ]]; then
  DEFAULT_SETTINGS="/hooks.json"
fi

if [[ "$EXPLICIT_SETTINGS" -eq 0 ]]; then
  SETTINGS_PATH="$DEFAULT_SETTINGS"
fi

format_cmd_path() {
  local p="$1"
  case "$p" in
    *'$'*|*'`'*|*'\'*|*'"'*|*'!'*|*$'\n'*)
      local sq="'"
      local esc="'\"'\"'"
      printf "'%s'" "${p//$sq/$esc}"
      ;;
    *[!A-Za-z0-9/._+:@-]*)
      printf '"%s"' "$p"
      ;;
    *)
      printf '%s' "$p"
      ;;
  esac
}

resolve_sibling_path() {
  local base_dir="$1"
  local target_name="$2"
  local candidate
  if [[ "$base_dir" == "/" ]]; then
    candidate="/$target_name"
  else
    candidate="$base_dir/$target_name"
  fi
  if [[ -e "$candidate" ]]; then
    printf '%s' "$candidate"
  else
    printf '%s' "$SCRIPT_DIR/$target_name"
  fi
}

if [[ "$INVOKED_PATH" != */* ]]; then
  if [[ -e "./$SCRIPT_NAME" ]]; then
    NORMALIZED_INVOKED="./$SCRIPT_NAME"
  else
    NORMALIZED_INVOKED="$SCRIPT_DIR/$SCRIPT_NAME"
  fi
else
  NORMALIZED_INVOKED="$INVOKED_PATH"
fi
INVOKED_DIR="$(/usr/bin/dirname "$NORMALIZED_INVOKED")"
DISPLAY_CMD="$(format_cmd_path "$NORMALIZED_INVOKED")"
CODEX_CMD="$(format_cmd_path "$(resolve_sibling_path "$INVOKED_DIR" "install_codex_hook.sh")")"

if [[ ( "$SCRIPT_NAME" == "install_codex_hook.sh" && "$TOOL" == "codex" ) || ( "$SCRIPT_NAME" == "install_claude_hook.sh" && "$TOOL" == "claude" ) ]]; then
  TOOL_FLAG=""
else
  TOOL_FLAG=" --tool $TOOL"
fi

usage() {
  /bin/cat <<EOF
用法：
  ${DISPLAY_CMD} [选项]

选项：
  --tool <工具>        指定 AI 工具（默认：${TOOL}；可选：claude / codex / workbuddy / trae / codebuddy / qoder / qoder-cn）
  --dry-run            仅预览将要写入或移除的 JSON 差异，不修改任何文件（默认；可与 --uninstall 组合预览卸载）
  --apply              备份现有配置并幂等写入 $TOOL_NAME Hooks（不可与 --dry-run 或 --uninstall 同时使用）
  --uninstall          备份现有配置并仅移除双子猫娘写入的 Hooks（可与 --dry-run 组合预览）
  --settings <路径>    指定目标配置文件路径（支持 --settings=路径，默认：${DEFAULT_SETTINGS}）
  --create-dir         配合 --settings 使用：目标父目录不存在时允许自动创建
  -h, --help           显示本帮助信息

环境变量：
  CODEX_HOME           接 Codex 时若自定义了配置目录，可传 CODEX_HOME=/自定义路径 ${CODEX_CMD} --apply
  NEKO_HOOK_TOOL       等价于 --tool

示例：
  # 预览安装 diff（默认 --dry-run）
  ${DISPLAY_CMD}${TOOL_FLAG}
  # 备份并安装到 $DEFAULT_SETTINGS
  ${DISPLAY_CMD}${TOOL_FLAG} --apply
EOF
  if [[ "$TOOL" != "trae" ]]; then
    /bin/cat <<EOF
  # 指定其他工具（如 Trae）
  ${DISPLAY_CMD} --tool trae --apply
EOF
  fi
  /bin/cat <<EOF
  # 自定义 Codex 配置目录
  CODEX_HOME=~/my-codex ${CODEX_CMD} --apply
  # 预览卸载 / 备份并干净卸载
  ${DISPLAY_CMD}${TOOL_FLAG} --uninstall --dry-run
  ${DISPLAY_CMD}${TOOL_FLAG} --uninstall
EOF
}

if [[ "$SHOW_HELP" -eq 1 ]]; then
  usage
  exit 0
fi

# 严格拦截互斥参数，避免修改历史命令时静默覆盖或误写盘（保留合法的 --uninstall --dry-run 预览组合）
if [[ "$EXPLICIT_APPLY" -eq 1 && "$EXPLICIT_UNINSTALL" -eq 1 ]]; then
  echo "[$TAG] 错误：--apply 与 --uninstall 不能同时使用（使用 --help 查看用法）" >&2
  exit 2
fi
if [[ "$EXPLICIT_APPLY" -eq 1 && "$EXPLICIT_DRY_RUN" -eq 1 ]]; then
  echo "[$TAG] 错误：--apply 与 --dry-run 不能同时使用（预览请只用 --dry-run，写入请只用 --apply）" >&2
  exit 2
fi

if [[ "$EXPLICIT_DRY_RUN" -eq 1 ]]; then
  DRY_RUN=1
elif [[ "$MODE" == "uninstall" || "$EXPLICIT_APPLY" -eq 1 ]]; then
  DRY_RUN=0
else
  DRY_RUN=1
fi

if [[ "$MODE" == "install" && ! -x "$DISPATCH_SCRIPT" ]]; then
  echo "[$TAG] 错误：未找到可执行转发脚本：$DISPATCH_SCRIPT" >&2
  exit 1
fi

# 没装命令行工具的 Mac 上 python3 只是个空壳，一调用就弹安装窗口，先说清楚再退出
if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
  echo "[$TAG] 还缺苹果的命令行工具。请先运行 xcode-select --install（或直接用 App 设置页一键接入，无需命令行工具）。" >&2
  exit 1
fi

/usr/bin/python3 - "$SETTINGS_PATH" "$DISPATCH_SCRIPT" "$MODE" "$DRY_RUN" "$TOOL" "$TOOL_NAME" "$EXPLICIT_SETTINGS" "$CREATE_DIR" <<'PY'
import copy
import datetime
import difflib
import json
import os
import shlex
import shutil
import stat
import sys
import tempfile

settings_path = os.path.expanduser(sys.argv[1])
dispatch_script = os.path.abspath(sys.argv[2])
mode = sys.argv[3]
dry_run = (sys.argv[4] == "1")
tool = sys.argv[5]
tool_name = sys.argv[6]
explicit_settings = (sys.argv[7] == "1")
create_dir = (sys.argv[8] == "1")
tag = f"install_{tool}_hook"

# 在 abspath 抹平末尾斜杠之前拦截文件夹路径（含 /、/.、/..），防止静默建成无后缀普通文件
if settings_path.endswith("/") or (os.sep and settings_path.endswith(os.sep)) or os.path.basename(settings_path) in (".", ".."):
    print(f"[{tag}] 错误：传入的路径是一个文件夹路径而非配置文件，请指定具体 JSON 文件（例如 .../settings.json）：{settings_path}", file=sys.stderr)
    sys.exit(1)

# 需接入的 Claude Code Hook 事件及其 matcher（None 表示不写）
# Notification 只接真正要人处理的几类；idle_prompt 会在完成 60 秒后再催一次，与完成提醒重复
NOTIFY_MATCHER = "permission_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input"
EVENT_SPECS = [
    ("UserPromptSubmit", None),
    ("PreToolUse", "*"),
    ("PostToolUse", "*"),
    ("PostToolUseFailure", "*"),
    ("SubagentStop", None),
    ("Stop", None),
    ("StopFailure", None),
    ("Notification", NOTIFY_MATCHER),
]
# 权限窗一弹出就发；Notification 要等 6 秒，在终端里打着字还会一直往后推
if tool == "claude":
    EVENT_SPECS.append(("PermissionRequest", "*"))
# Codex 没有失败类和通知类事件；等审批、被打断各有专门事件。
# 不接 SubagentStop：主对话收尾后子智能体才结束时，会把「完成了」又变回「干活中」
if tool == "codex":
    EVENT_SPECS = [
        ("UserPromptSubmit", None),
        ("PreToolUse", "*"),
        ("PostToolUse", "*"),
        ("PermissionRequest", "*"),
        ("Interrupt", None),
        ("Stop", None),
    ]

elif tool in ("workbuddy", "qoder", "qoder-cn"):
    # 等审批走专门的 PermissionRequest；不接 SubagentStop，理由同 Codex
    EVENT_SPECS = [
        ("UserPromptSubmit", None),
        ("PreToolUse", "*"),
        ("PostToolUse", "*"),
        ("PermissionRequest", "*"),
        ("Stop", None),
    ]
    if tool != "workbuddy":
        EVENT_SPECS.append(("PostToolUseFailure", "*"))
    if tool == "qoder-cn":  # 国际版文档没列这个事件
        EVENT_SPECS.append(("StopFailure", None))
elif tool == "trae":
    # Trae 的 matcher 是正则，写 "*" 不合法，要匹配全部就不写
    EVENT_SPECS = [
        ("UserPromptSubmit", None),
        ("PreToolUse", None),
        ("PostToolUse", None),
        ("Notification", "permission_prompt|ask_user_question|document_review|browser_interaction"),
        ("Stop", None),
    ]


def matches_repo_dispatch_path(raw_path: str) -> bool:
    parts = [p for p in raw_path.split("/") if p]
    if len(parts) < 4 or parts[-3:] != ["plugin", "hooks", "dispatch.sh"]:
        return False
    repo_dir = parts[-4]
    if repo_dir == "gemini-neko-pet":
        return True
    return repo_dir.startswith("gemini-neko-pet") and repo_dir[len("gemini-neko-pet")] in "-_ ."


def is_our_hook_command(cmd: object) -> bool:
    if not isinstance(cmd, str):
        return False
    candidates = [cmd]
    try:
        candidates.extend(shlex.split(cmd))
    except ValueError:
        pass
    if any(matches_repo_dispatch_path(c) for c in candidates):
        return True
    return (
        dispatch_script in cmd
        or shlex.quote(dispatch_script) in cmd
        # 发布版：数据目录里的那份，以及早期直接指向 App 包内的写法
        or "GeminiNekoPet/connect/plugin/hooks/dispatch.sh" in cmd
        or ".app/Contents/Resources/connect/plugin/hooks/dispatch.sh" in cmd
    )


def strip_our_entries(event_list: list) -> list:
    cleaned = []
    for entry in event_list:
        if not isinstance(entry, dict):
            cleaned.append(entry)
            continue
        inner_hooks = entry.get("hooks")
        if isinstance(inner_hooks, list):
            kept_hooks = [
                h for h in inner_hooks
                if not (isinstance(h, dict) and is_our_hook_command(h.get("command")))
            ]
            if kept_hooks:
                new_entry = copy.deepcopy(entry)
                new_entry["hooks"] = kept_hooks
                cleaned.append(new_entry)
            # 若整个 entry 原本仅含我们的 hook，则整条移除
        elif is_our_hook_command(entry.get("command")):
            continue
        else:
            cleaned.append(entry)
    return cleaned


# 有人用软链接把设置放在别处统一管理：要改链接指向的真实文件，不能把链接本身换掉
if os.path.islink(settings_path) and not os.path.exists(settings_path):
    print(f"[{tag}] 错误：设置文件是一个失效的软链接，已拒绝修改（{settings_path}）", file=sys.stderr)
    sys.exit(1)

settings_parent = os.path.dirname(os.path.abspath(settings_path))
# 向上追溯至首个存在的祖先节点，提前拦截单级/多级嵌套的同名普通文件占用与失效软链父路径
cur_ancestor = settings_parent
while cur_ancestor and not os.path.lexists(cur_ancestor):
    nxt_ancestor = os.path.dirname(cur_ancestor)
    if nxt_ancestor == cur_ancestor:
        break
    cur_ancestor = nxt_ancestor
if os.path.islink(cur_ancestor) and not os.path.exists(cur_ancestor):
    print(f"[{tag}] 错误：配置目录路径包含失效的软链接，已拒绝修改（{cur_ancestor}）", file=sys.stderr)
    sys.exit(1)
if os.path.lexists(cur_ancestor) and not os.path.isdir(cur_ancestor):
    print(f"[{tag}] 错误：无法使用配置目录，路径中存在同名普通文件占用（{cur_ancestor}）", file=sys.stderr)
    sys.exit(1)

missing_parent = not os.path.isdir(settings_parent)
if mode == "install" and missing_parent:
    if not explicit_settings:
        msg = f"[{tag}] 没找到 {tool_name} 的配置目录：{settings_parent}。请先安装并打开一次 {tool_name}，再来接入。"
        if create_dir:
            msg += "（提示：--create-dir 仅配合 --settings <路径> 生效）"
        if dry_run:
            print(f"{msg}（当前仅为预览，直接加 --apply 将被拒绝）", file=sys.stderr)
        else:
            print(msg, file=sys.stderr)
            sys.exit(1)
    elif not create_dir:
        msg = f"[{tag}] 错误：指定的配置目录不存在（{settings_parent}），请核对路径是否拼错；如确需自动创建请加 --create-dir。"
        if dry_run:
            print(f"{msg}（当前仅为预览）", file=sys.stderr)
        else:
            print(msg, file=sys.stderr)
            sys.exit(1)

real_path = os.path.realpath(settings_path)

existed = os.path.exists(settings_path)
if existed:
    if os.path.isdir(real_path):
        print(f"[{tag}] 错误：传入的路径是一个文件夹而不是配置文件，已拒绝修改（{settings_path}）", file=sys.stderr)
        sys.exit(1)
    try:
        with open(settings_path, "r", encoding="utf-8-sig") as f:
            raw_before = f.read()
    except PermissionError:
        print(f"[{tag}] 错误：没有权限读取配置文件，请检查文件权限后再试（{settings_path}）", file=sys.stderr)
        sys.exit(1)
    except UnicodeDecodeError:
        print(f"[{tag}] 错误：目标文件不是有效的 UTF-8 文本，已拒绝修改（{settings_path}）", file=sys.stderr)
        sys.exit(1)
    except OSError as exc:
        print(f"[{tag}] 错误：无法读取配置文件（{settings_path}）：{exc.strerror or exc}", file=sys.stderr)
        sys.exit(1)
    try:
        data = json.loads(raw_before) if raw_before.strip() else {}
    except json.JSONDecodeError as exc:
        print(f"[{tag}] 错误：目标文件不是合法 JSON，已拒绝修改（如包含 // 注释请先去掉；位置：第 {exc.lineno} 行第 {exc.colno} 列；{settings_path}）", file=sys.stderr)
        sys.exit(1)
    if not isinstance(data, dict):
        print(f"[{tag}] 错误：目标文件根节点必须是 JSON 对象（{settings_path}）", file=sys.stderr)
        sys.exit(1)
else:
    raw_before = ""
    data = {}
    if mode == "uninstall":
        print(f"[{tag}] 目标文件不存在，无需卸载：{settings_path}")
        sys.exit(0)

updated = copy.deepcopy(data)
hooks_section = updated.get("hooks")
if hooks_section is None:
    hooks_section = {}
elif not isinstance(hooks_section, dict):
    print(f"[{tag}] 错误：现有配置中 hooks 字段不是对象，已拒绝修改。", file=sys.stderr)
    sys.exit(1)

if mode == "install":
    for event_name, matcher in EVENT_SPECS:
        existing_list = hooks_section.get(event_name, [])
        if not isinstance(existing_list, list):
            print(f"[{tag}] 错误：hooks.{event_name} 不是数组，已拒绝修改。", file=sys.stderr)
            sys.exit(1)
        cleaned = strip_our_entries(existing_list)
        # 仅当路径真含会触发 Shell 展开的特殊字符时改用 shlex.quote；
        # 常规路径严格保持双引号字节不变，避免无端使现有 Codex 用户的 /hooks 信任白名单失效。
        quoted_script = shlex.quote(dispatch_script) if any(ch in dispatch_script for ch in '$`\\"\n') else f'"{dispatch_script}"'
        command_str = f"{quoted_script} {event_name}"
        new_entry = {"hooks": [{"type": "command", "command": command_str, "timeout": 2}]}
        if matcher:
            new_entry = {"matcher": matcher, **new_entry}
        cleaned.append(new_entry)
        hooks_section[event_name] = cleaned
    if tool == "trae":
        updated.setdefault("version", 1)
    updated["hooks"] = hooks_section
else:
    for event_name in list(hooks_section.keys()):
        existing_list = hooks_section.get(event_name)
        if not isinstance(existing_list, list):
            continue
        cleaned = strip_our_entries(existing_list)
        if cleaned:
            hooks_section[event_name] = cleaned
        else:
            del hooks_section[event_name]
    if hooks_section:
        updated["hooks"] = hooks_section
    elif "hooks" in updated:
        del updated["hooks"]

before_canonical = json.dumps(data, ensure_ascii=False, indent=2) + "\n" if existed else ""
after_canonical = json.dumps(updated, ensure_ascii=False, indent=2) + "\n"
changed = (data != updated) or (not existed and mode == "install")

if dry_run:
    action_label = "安装" if mode == "install" else "卸载"
    print(f"[{tag}] [DRY-RUN] 模式：{action_label}预览（不会修改任何文件）")
    print(f"[{tag}] 目标路径：{settings_path}")
    if not changed:
        print(f"[{tag}] 检测结果：已是目标状态，无需变更。")
        sys.exit(0)
    diff = difflib.unified_diff(
        before_canonical.splitlines(keepends=True),
        after_canonical.splitlines(keepends=True),
        fromfile=f"{settings_path} (当前)",
        tofile=f"{settings_path} (变更后)",
    )
    sys.stdout.writelines(diff)
    if mode == "install":
        if missing_parent:
            print(f"\n[{tag}] 提示：上述配置目录尚未存在，直接执行 --apply 会被拦截。如需切换其他 AI 工具或查看全部参数，请加 --help。")
        else:
            print(f"\n[{tag}] 如确认无误，请加 --apply 执行备份并落盘。")
    else:
        print(f"\n[{tag}] 如确认无误，请去掉 --dry-run 执行备份并卸载。")
    sys.exit(0)

if not changed:
    print(f"[{tag}] 已是目标状态，无需修改：{settings_path}")
    sys.exit(0)

# 备份与写盘前先检查只读锁，绝不绕过用户特意设置的 chmod 444 只读保护
if existed:
    try:
        st_real = os.stat(real_path)
    except OSError as exc:
        print(f"[{tag}] 错误：无法读取配置文件属性（{settings_path}）：{exc.strerror or exc}", file=sys.stderr)
        sys.exit(1)
    if (st_real.st_mode & 0o222) == 0 or not os.access(real_path, os.W_OK):
        print(f"[{tag}] 错误：配置文件被设为只读，已拒绝修改，请先取消只读权限后再试（{settings_path}）", file=sys.stderr)
        sys.exit(1)

parent_dir = os.path.dirname(real_path)
try:
    os.makedirs(parent_dir, exist_ok=True)
except (FileExistsError, NotADirectoryError):
    print(f"[{tag}] 错误：无法创建配置目录，路径中存在同名普通文件占用（{parent_dir}）", file=sys.stderr)
    sys.exit(1)
except PermissionError:
    print(f"[{tag}] 错误：没有权限创建配置目录，请检查文件夹读写权限（{parent_dir}）", file=sys.stderr)
    sys.exit(1)
except OSError as exc:
    print(f"[{tag}] 错误：无法创建或访问配置目录（{parent_dir}）：{exc.strerror or exc}", file=sys.stderr)
    sys.exit(1)

if not os.access(parent_dir, os.W_OK):
    print(f"[{tag}] 错误：没有权限写入配置目录，请检查文件夹读写权限后再试（{parent_dir}）", file=sys.stderr)
    sys.exit(1)

backup_path = None
if existed:
    backup_dir = os.path.dirname(os.path.abspath(settings_path))
    if not os.access(backup_dir, os.W_OK):
        print(f"[{tag}] 错误：没有权限在该目录创建备份文件，请检查文件夹读写权限后再试（{backup_dir}）", file=sys.stderr)
        sys.exit(1)
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup_path = f"{settings_path}.bak.{ts}"
    suffix = 1
    while os.path.exists(backup_path):
        backup_path = f"{settings_path}.bak.{ts}.{suffix}"
        suffix += 1
    try:
        shutil.copy2(real_path, backup_path)
    except OSError as exc:
        print(f"[{tag}] 错误：备份原配置失败，已中止修改（{backup_path}）：{exc.strerror or exc}", file=sys.stderr)
        sys.exit(1)

tmp_path = None
try:
    fd, tmp_path = tempfile.mkstemp(prefix=".settings.", suffix=".tmp", dir=parent_dir)
    with os.fdopen(fd, "w", encoding="utf-8") as tmp_file:
        tmp_file.write(after_canonical)
    if existed:
        os.chmod(tmp_path, stat.S_IMODE(st_real.st_mode))
    os.replace(tmp_path, real_path)
except OSError as exc:
    if tmp_path and os.path.exists(tmp_path):
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
    print(f"[{tag}] 错误：写入配置文件失败，请检查目录读写权限（{settings_path}）：{exc.strerror or exc}", file=sys.stderr)
    sys.exit(1)

action_done = "安装完成" if mode == "install" else "卸载完成"
print(f"[{tag}] {action_done}：{settings_path}")
if backup_path:
    if mode == "uninstall":
        print(f"[{tag}] 卸载前配置已备份至：{backup_path}（仅含本次移除前状态；手动恢复原始配置请选时间最早的备份）")
    else:
        print(f"[{tag}] 原配置已备份至：{backup_path}")
if mode == "install":
    if tool == "codex":
        print(f"[{tag}] 还差一步：打开 Codex，输入 /hooks，把这几条设为信任（桌面版在 设置 → Hooks）。不点信任不会生效；升级或改过配置后也要重新信任一次。")
    elif tool == "trae":
        print(f"[{tag}] 还差一步：重启 Trae，再到「设置 → Hooks」确认新加的配置是启用的（如开启了「导入 CLAUDE 中的 Hooks 配置」，Claude Code 与 Trae 只接一个即可，避免重复提醒）。")
    elif tool in ("workbuddy", "codebuddy", "qoder", "qoder-cn"):
        print(f"[{tag}] 还差一步：请完全退出（⌘Q）{tool_name} 再重新打开，接入才会生效。")
    elif tool == "claude":
        print(f"[{tag}] 提示：已经开着的 Claude Code 对话请重开后再试。")
PY

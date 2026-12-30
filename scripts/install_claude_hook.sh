#!/usr/bin/env bash
set -euo pipefail

# 安全幂等的 AI 工具 Hooks 安装与卸载脚本，默认接 Claude Code；其他家配置结构相同，用 NEKO_HOOK_TOOL 指定
# （codex / workbuddy / trae / codebuddy / qoder / qoder-cn）
# 特点：
# 1) 默认 --dry-run，仅打印变更预览，绝不触碰用户 ~/.claude/settings.json；
# 2) --apply / --uninstall 实际落盘前校验合法 JSON、带时间戳备份原文件并原子替换；
# 3) 精准按本仓库 dispatch.sh 路径识别幂等更新/卸载，完整保留用户其他 hooks 与设置。

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DISPATCH_SCRIPT="$ROOT_DIR/plugin/hooks/dispatch.sh"
TOOL="${NEKO_HOOK_TOOL:-claude}"
TAG="install_${TOOL}_hook"
case "$TOOL" in
  claude) TOOL_NAME="Claude Code"; DEFAULT_SETTINGS="$HOME/.claude/settings.json" ;;
  codex) TOOL_NAME="Codex"; DEFAULT_SETTINGS="${CODEX_HOME:-$HOME/.codex}/hooks.json" ;;
  workbuddy) TOOL_NAME="WorkBuddy"; DEFAULT_SETTINGS="$HOME/.workbuddy/settings.json" ;;
  trae) TOOL_NAME="Trae 国内版"; DEFAULT_SETTINGS="$HOME/.trae-cn/hooks.json" ;;
  codebuddy) TOOL_NAME="CodeBuddy"; DEFAULT_SETTINGS="$HOME/.codebuddy/settings.json" ;;
  qoder) TOOL_NAME="Qoder"; DEFAULT_SETTINGS="$HOME/.qoder/settings.json" ;;
  qoder-cn) TOOL_NAME="Qoder 国内版"; DEFAULT_SETTINGS="$HOME/.qoder-cn/settings.json" ;;
  *) echo "[install_hook] 错误：不认识的工具 $TOOL" >&2; exit 2 ;;
esac
SETTINGS_PATH="$DEFAULT_SETTINGS"
MODE="install"
DRY_RUN=1
EXPLICIT_APPLY=0
EXPLICIT_DRY_RUN=0

usage() {
  cat <<EOF
用法：
  ./scripts/$TAG.sh [选项]

选项：
  --dry-run            仅预览将要写入或移除的 JSON 差异，不修改任何文件（默认）
  --apply              备份现有配置并幂等写入 $TOOL_NAME Hooks
  --uninstall          备份现有配置并仅移除 双子猫娘写入的 Hooks（可与 --dry-run 组合预览）
  --settings <路径>    指定目标配置文件路径（默认：$DEFAULT_SETTINGS）
  -h, --help           显示本帮助信息

示例：
  ./scripts/$TAG.sh                     # 预览安装 diff（默认 --dry-run）
  ./scripts/$TAG.sh --apply             # 备份并安装到 $DEFAULT_SETTINGS
  ./scripts/$TAG.sh --uninstall --dry-run
  ./scripts/$TAG.sh --uninstall         # 备份并干净卸载
EOF
}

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
      shift
      ;;
    --settings)
      if [[ $# -lt 2 ]]; then
        echo "[$TAG] 错误：--settings 需要指定文件路径" >&2
        exit 2
      fi
      SETTINGS_PATH="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[$TAG] 未知参数：$1（使用 --help 查看用法）" >&2
      exit 2
      ;;
  esac
done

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

if [[ "$MODE" == "install" && "$DRY_RUN" -eq 0 && "$SETTINGS_PATH" == "$DEFAULT_SETTINGS" && ! -d "$(dirname "$SETTINGS_PATH")" ]]; then
  echo "[$TAG] 没找到 $TOOL_NAME 的配置目录：$(dirname "$SETTINGS_PATH")。请先安装并打开一次 $TOOL_NAME，再来接入。" >&2
  exit 1
fi

# 没装命令行工具的 Mac 上 python3 只是个空壳，一调用就弹安装窗口，先说清楚再退出
if ! /usr/bin/xcode-select -p >/dev/null 2>&1; then
  echo "[$TAG] 还缺苹果的命令行工具。请先运行 xcode-select --install，装好后再来接入。" >&2
  exit 1
fi

/usr/bin/python3 - "$SETTINGS_PATH" "$DISPATCH_SCRIPT" "$MODE" "$DRY_RUN" "$TOOL" <<'PY'
import copy
import datetime
import difflib
import json
import os
import shlex
import shutil
import sys
import tempfile

settings_path = os.path.expanduser(sys.argv[1])
dispatch_script = os.path.abspath(sys.argv[2])
mode = sys.argv[3]
dry_run = (sys.argv[4] == "1")
tool = sys.argv[5]
tag = f"install_{tool}_hook"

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


def is_our_hook_command(cmd: object) -> bool:
    if not isinstance(cmd, str):
        return False
    return (
        dispatch_script in cmd
        or "gemini-neko-pet/plugin/hooks/dispatch.sh" in cmd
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
real_path = os.path.realpath(settings_path)

existed = os.path.exists(settings_path)
if existed:
    try:
        with open(settings_path, "r", encoding="utf-8") as f:
            raw_before = f.read()
        data = json.loads(raw_before) if raw_before.strip() else {}
    except Exception as exc:
        print(f"[{tag}] 错误：目标文件不是合法 JSON，已拒绝修改（{settings_path}）：{exc}", file=sys.stderr)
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
        print(f"\n[{tag}] 如确认无误，请加 --apply 执行备份并落盘。")
    else:
        print(f"\n[{tag}] 如确认无误，请去掉 --dry-run 执行备份并卸载。")
    sys.exit(0)

if not changed:
    print(f"[{tag}] 已是目标状态，无需修改：{settings_path}")
    sys.exit(0)

parent_dir = os.path.dirname(real_path)
os.makedirs(parent_dir, exist_ok=True)

backup_path = None
if existed:
    ts = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup_path = f"{settings_path}.bak.{ts}"
    suffix = 1
    while os.path.exists(backup_path):
        backup_path = f"{settings_path}.bak.{ts}.{suffix}"
        suffix += 1
    shutil.copy2(settings_path, backup_path)

fd, tmp_path = tempfile.mkstemp(prefix=".settings.", suffix=".tmp", dir=parent_dir)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as tmp_file:
        tmp_file.write(after_canonical)
    if existed:
        st = os.stat(settings_path)
        os.chmod(tmp_path, st.st_mode & 0o777)
    os.replace(tmp_path, real_path)
except Exception:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)
    raise

action_done = "安装完成" if mode == "install" else "卸载完成"
print(f"[{tag}] {action_done}：{settings_path}")
if backup_path:
    print(f"[{tag}] 原配置已备份至：{backup_path}")
if tool == "codex" and mode == "install":
    print(f"[{tag}] 还差一步：打开 Codex，输入 /hooks，把这几条设为信任（桌面版在 设置 → Hooks）。不点信任不会生效。")
PY

#!/usr/bin/env bash
set -euo pipefail

# 接入 Codex：默认只预览，--apply 写入，--uninstall 取消；配置结构与 Claude Code 相同，共用同一套安装逻辑
NEKO_HOOK_TOOL=codex exec "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/install_claude_hook.sh" "$@"

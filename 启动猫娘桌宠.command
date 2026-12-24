#!/usr/bin/env bash
# 双击一键启动 双子猫娘（macOS Finder 双击运行）
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_BUNDLE="$ROOT_DIR/dist/GeminiNekoPet.app"

pause_on_error() {
  echo ""
  echo "按回车键关闭窗口..."
  read -r _ || true
}

echo "=========================================="
echo "  双子猫娘 - 一键启动"
echo "=========================================="

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "[启动] 未找到 dist/GeminiNekoPet.app，正在首次编译打包..."
  if ! "$ROOT_DIR/scripts/build_app.sh"; then
    echo "[错误] 自动编译失败，请查看上方日志。" >&2
    pause_on_error
    exit 1
  fi
fi

if pgrep -x GeminiNekoPet >/dev/null 2>&1; then
  echo "[启动] 检测到桌宠已在运行，正在唤醒并显示到桌面..."
  # 利用应用内单实例锁发送 wake 信号唤醒旧实例（解除隐藏并前置），新进程自动退出
  if ! open -n "$APP_BUNDLE"; then
    echo "[错误] 唤醒失败，请尝试重启桌宠。" >&2
    pause_on_error
    exit 1
  fi
else
  echo "[启动] 正在启动 双子猫娘..."
  if ! open "$APP_BUNDLE"; then
    echo "[错误] 启动失败，请检查 dist/GeminiNekoPet.app 状态。" >&2
    pause_on_error
    exit 1
  fi
fi

# 确认进程存活（最多等待 3 秒）
started=0
for _ in 1 2 3 4 5 6; do
  if pgrep -x GeminiNekoPet >/dev/null 2>&1; then
    started=1
    break
  fi
  sleep 0.5
done

if [[ "$started" -ne 1 ]]; then
  echo "[错误] 启动后未检测到 GeminiNekoPet 进程，可能被系统拦截或启动异常。" >&2
  echo "提示：可尝试在终端运行：$APP_BUNDLE/Contents/MacOS/GeminiNekoPet 查看详细日志。" >&2
  pause_on_error
  exit 1
fi

echo ""
echo "✅ 双子猫娘已启动！"
echo "   - 顶部系统菜单栏可点击猫耳图标打开「偏好设置」"
echo "   - 右键桌面角色可唤出快捷面板"
echo "   - 本窗口可以安全关闭（桌宠会继续在桌面常驻）"
echo ""

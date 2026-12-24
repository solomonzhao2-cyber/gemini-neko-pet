#!/usr/bin/env bash
set -euo pipefail

# 本地 Live2D 运行时与官方免费示例模型一键就位脚本
# 说明：闭源 live2dcubismcore.min.js 与第三方模型仅下载至本机 Application Support，严禁提交进 Git 仓库。

LIVE2D_ROOT="$HOME/Library/Application Support/GeminiNekoPet/live2d"
mkdir -p "$LIVE2D_ROOT/runtime" "$LIVE2D_ROOT/models"

echo "[setup_live2d] 1/2 下载官方 live2dcubismcore.min.js 至本地 runtime/..."
/usr/bin/curl -fsSL "https://cubism.live2d.com/sdk-web/cubismcore/live2dcubismcore.min.js" \
  -o "$LIVE2D_ROOT/runtime/live2dcubismcore.min.js"

if [[ ! -f "$LIVE2D_ROOT/models/Mao/Mao.model3.json" ]]; then
  echo "[setup_live2d] 2/2 通过 sparse-checkout 拉取官方免费学习示例 Mao..."
  TMP_CLONE="$(mktemp -d /tmp/neko-live2d-fetch.XXXXXX)"
  trap 'rm -rf "$TMP_CLONE"' EXIT
  git clone --depth 1 --filter=blob:none --sparse https://github.com/Live2D/CubismWebSamples.git "$TMP_CLONE"
  git -C "$TMP_CLONE" sparse-checkout set Samples/Resources/Mao
  rm -rf "$LIVE2D_ROOT/models/Mao"
  cp -R "$TMP_CLONE/Samples/Resources/Mao" "$LIVE2D_ROOT/models/Mao"
else
  echo "[setup_live2d] 2/2 本地已存在 models/Mao，跳过重复下载。"
fi

echo "[setup_live2d] 就绪：$LIVE2D_ROOT"

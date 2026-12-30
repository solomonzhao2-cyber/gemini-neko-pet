#!/usr/bin/env bash
set -euo pipefail

# 下载开源 .vrma 动作到本地自用 Application Support（绝不进入 Git 仓库）。
# 说明：VRM1_Sample.vrm 仅用于本地建模取材（运行时已被 VRMModelCatalog 过滤，不作为展示角色）；
# 若需直接运行 3D 展示角色：发布版安装包内置直读，自编译版本可从 Releases 压缩包内的
# 双子猫娘.app/Contents/Resources/vrm_bundle/models/ 复制内置角色模型到 models/ 目录。
VRM_ROOT="$HOME/Library/Application Support/GeminiNekoPet/vrm"
VRM_MODELS_DIR="$VRM_ROOT/models"
VRM_ANIMS_DIR="$VRM_ROOT/animations"
mkdir -p "$VRM_MODELS_DIR" "$VRM_ANIMS_DIR"

SAMPLE_OUT="$VRM_MODELS_DIR/VRM1_Sample.vrm"
SAMPLE_URL="https://pixiv.github.io/three-vrm/packages/three-vrm/examples/models/VRM1_Constraint_Twist_Sample.vrm"

if [[ -s "$SAMPLE_OUT" ]]; then
  echo "[setup_vrm] 样例模型已就绪: $SAMPLE_OUT"
else
  echo "[setup_vrm] 正在下载 pixiv 官方开源样例 VRM 1.0 模型..."
  curl -fSL --connect-timeout 15 --max-time 90 "$SAMPLE_URL" -o "$SAMPLE_OUT"
  echo "[setup_vrm] 下载完成: $SAMPLE_OUT"
fi

# 待机动作 idle_loop（MIT，出自 pixiv/ChatVRM）。同目录其它动作不允许再分发，不要加进来
IDLE_OUT="$VRM_ANIMS_DIR/idle_loop.vrma"
if [[ -s "$IDLE_OUT" ]]; then
  echo "[setup_vrm] 动作已就绪: idle_loop.vrma"
else
  echo "[setup_vrm] 正在下载动作 idle_loop.vrma..."
  curl -fSL --connect-timeout 15 --max-time 60 "https://raw.githubusercontent.com/pixiv/ChatVRM/main/public/idle_loop.vrma" -o "$IDLE_OUT" || echo "[setup_vrm] 警告: idle_loop.vrma 下载失败（运行期将自动降级）"
fi

# CC0-1.0 开源基础运动与坐姿动捕包（Sanami/open-vrma Quaternius UAL 1/2，纯本地存放不入 Git）
OPEN_VRMA_BASE="https://huggingface.co/datasets/Sanami/open-vrma/resolve/main"
OPEN_VRMA_LIST=(
  "quaternius/ual1/Walk_Loop.vrma"
  "quaternius/ual1/Jog_Fwd_Loop.vrma"
  "quaternius/ual1/Crouch_Idle_Loop.vrma"
  "quaternius/ual1/Crouch_Fwd_Loop.vrma"
  "quaternius/ual1/Jump_Start.vrma"
  "quaternius/ual1/Jump_Loop.vrma"
  "quaternius/ual1/Jump_Land.vrma"
  "quaternius/ual1/Sitting_Enter.vrma"
  "quaternius/ual1/Sitting_Idle_Loop.vrma"
  "quaternius/ual1/Sitting_Exit.vrma"
  "quaternius/ual1/Sitting_Talking_Loop.vrma"
  "quaternius/ual1/Idle_Talking_Loop.vrma"
  "quaternius/ual2/Idle_FoldArms_Loop.vrma"
  "quaternius/ual2/Yes.vrma"
)
for rel in "${OPEN_VRMA_LIST[@]}"; do
  fname="$(basename "$rel")"
  OUT="$VRM_ANIMS_DIR/$fname"
  if [[ -s "$OUT" ]]; then
    echo "[setup_vrm] CC0 运动动作已就绪: $fname"
  else
    echo "[setup_vrm] 正在下载 CC0-1.0 运动动作 $fname..."
    curl -fSL --connect-timeout 15 --max-time 60 "$OPEN_VRMA_BASE/$rel" -o "$OUT" || echo "[setup_vrm] 警告: $fname 下载失败（运行期将自动降级）"
  fi
done

# LicenseRef-CMU-Mocap 开源动捕（仅本地存放不入 Git；绝非 CC0）
# 归属声明：The data used in this project was obtained from mocap.cs.cmu.edu.
# The database was created with funding from NSF EIA-0196217.
RAW_CMU_DIR="$VRM_ANIMS_DIR/raw_cmu"
mkdir -p "$RAW_CMU_DIR"
CMU_VRMA_LIST=(
  "cmu/141_13.vrma"  # Stretch & Yawn (3.03s)
  "cmu/141_16.vrma"  # Wave Hello (2.47s)
  "cmu/142_08.vrma"  # Happy Cheer (25.23s -> 离线裁剪 3.2s 精华段)
)
for rel in "${CMU_VRMA_LIST[@]}"; do
  fname="$(basename "$rel")"
  OUT="$RAW_CMU_DIR/$fname"
  if [[ -s "$OUT" ]]; then
    echo "[setup_vrm] CMU 原始动捕已就绪: $fname"
  else
    echo "[setup_vrm] 正在下载 CMU Mocap (NSF EIA-0196217) 动作 $fname..."
    curl -fSL --connect-timeout 15 --max-time 90 "$OPEN_VRMA_BASE/$rel" -o "$OUT" || echo "[setup_vrm] 警告: $fname 下载失败（运行期将自动降级）"
  fi
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SCRIPT_DIR/clean_vrma_clips.py" ]]; then
  echo "[setup_vrm] 正在离线清洗 CMU 动捕并输出标准 VRMA..."
  python3 "$SCRIPT_DIR/clean_vrma_clips.py" --raw-dir "$RAW_CMU_DIR" --out-dir "$VRM_ANIMS_DIR" || echo "[setup_vrm] 警告: VRMA 清洗失败（将回退程序化动作）"
fi

ls -lh "$VRM_MODELS_DIR" "$VRM_ANIMS_DIR"

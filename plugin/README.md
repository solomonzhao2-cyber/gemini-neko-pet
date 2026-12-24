# 双子猫娘 Antigravity 插件

将 Antigravity 的 `PreInvocation`、`PreToolUse`、`PostToolUse` 与 `Stop` 生命周期事件通过本地 Unix Socket 毫秒级同步给 `GeminiNekoPet.app`。

## 核心保障
- **零阻塞：** 纯 `/bin/sh` + `/usr/bin/curl` 短超时直推，无解释器冷启动；严格输出 `{}` 并 `exit 0`。
- **离线兜底：** 若 `Stop` 触发时桌宠未运行，默认保持安静；只有打开「离线兜底」才会在后台播放完成提示音。

## 安装
把本目录复制到 `~/.gemini/config/plugins/gemini-neko-pet/`，下一轮对话自动生效。

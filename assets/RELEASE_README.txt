双子猫娘（测试版）
================

需要：macOS 14 或更新，苹果芯片和 Intel 的 Mac 都可以（Intel 版还没在真机上试过，有问题欢迎反馈）。

【安装】
1. 把本文件夹里的 双子猫娘.app（带猫娘图标的程序，不是外层「双子猫娘」文件夹）拖进「应用程序」文件夹。
2. 双击打开。第一次会弹窗说「Apple 无法验证」，这是因为没有办苹果的付费认证。
   在弹窗里点「完成」，有的系统上叫「取消」（不要点「移到废纸篓」），
   再打开「系统设置 → 隐私与安全性」，拉到底，点「仍要打开」。只需要做一次。
   · 如果系统直接提示「已损坏，无法打开，应移到废纸篓」：这多半不是没下完整，而是未公证包被浏览器加了下载隔离标记。拖进「应用程序」后，按 ⌘空格 搜「终端」回车打开，粘贴下面这行回车就会自动放行并打开（若提示 No such file，说明还没拖进「应用程序」）：
     xattr -cr "/Applications/双子猫娘.app" && echo "✅ 放行成功，正在打开双子猫娘…" && open "/Applications/双子猫娘.app"
3. 她会出现在桌面上，菜单栏也有图标（没有 Dock 图标，全屏看视频或写代码时会自动躲起来）。右键点她，就能打开功能面板。默认每 45 分钟会有一次轻柔久坐提醒，不想开可在「设置 → 伴侣与 AI → 休息提醒」关闭。

【换角色、换样子】
右键点她 → 设置 → 外观与模型。
角色有 Gemini、Claude、GPT；样子有 3D、动画版、简洁模式，随便搭配。
角色语音默认关闭（免得在办公室突然出声），想听她开口说话可在「设置 → 声音与语音」里打开。

【聊天（可选）】
右键 → 聊一句，按提示选一家 AI，粘贴你自己的密钥。
不接也能玩，其它功能都不需要。

【让她在 AI 跑完时叫你（可选）】
右键点她 → 设置 → 伴侣与 AI，在你用的工具旁边点「接入」（设置页一键接入无需安装苹果命令行工具）。
支持 Claude Code、Antigravity，以及 Codex、WorkBuddy、Trae（国内版）、CodeBuddy、Qoder（含国内版）（后 5 家为测试中，暂仅过模拟测试）。
改设置前都会先备份你原来的设置（Antigravity 默认不改设置，仅插件被关掉点「打开」时会先备份再开启）。接完把 AI 工具完全退出再打开才生效。
Codex 还差一步：在 Codex 里输入 /hooks，把新加的几条设为信任（桌面版在 设置 → Hooks），不点信任不会生效；升级或改过配置后也要重新信任一次。
Trae 重启后，到它的 设置 → Hooks 里确认新加的配置是启用的；如果那里开了「导入 CLAUDE 中的 Hooks 配置」，Claude Code 和 Trae 只接一个就行，免得提醒两遍。
想取消，再点一次同一个按钮。

【从旧版更新】
在「设置 → 关于」可查看当前版本并直达发布页。更新时先从菜单栏退出，再把新的 App 拖进「应用程序」选「替换」。设置和记忆都会保留。

【卸载】
推荐先点「设置 → 关于 → 卸载前一键清理」（自动取消全部 AI 接入并关闭开机自启；若曾用命令行自定义 CODEX_HOME 接入，需单独跑命令行 --uninstall 取消），再退出并把「双子猫娘.app」拖进废纸篓。
她的设置、记忆和聊天密钥存在下面这个文件夹，不想留就一起删掉（内置 3D 模型随 App 本体清理，不会滞留大文件）：
~/Library/Application Support/GeminiNekoPet

若已提前删掉 App（不联网也能清干净）：
1. 关开机自启：打开「系统设置 → 通用 → 登录项与扩展」，关闭或移除「双子猫娘」。
2. 若接过 Antigravity：在访达按 ⇧⌘G 进入 ~/.gemini/config/plugins，删掉 gemini-neko-pet。
3. 若接过其他 AI 工具：
   · 数据目录还没删时，先在终端运行卸载命令，再删上面的数据目录：
     "$HOME/Library/Application Support/GeminiNekoPet/connect/scripts/install_claude_hook.sh" --uninstall
     CODEX_HOME="$HOME/.codex" "$HOME/Library/Application Support/GeminiNekoPet/connect/scripts/install_codex_hook.sh" --uninstall
     （其他工具把上面第一行加上 --tool workbuddy / trae / codebuddy / qoder / qoder-cn 再执行）
   · 数据目录也已删掉时，可用原配置旁边时间最早（接入前）的那份 .bak. 备份文件覆盖还原（不要误选卸载时生成的新备份；若接入前原本没有该文件、也就没有 .bak. 备份，直接删掉它即可）：
     ~/.claude/settings.json、~/.codex/hooks.json、~/.workbuddy/settings.json、
     ~/.trae-cn/hooks.json、~/.codebuddy/settings.json、~/.qoder/settings.json、~/.qoder-cn/settings.json

【常见问题】
· 找不到「仍要打开」：先双击一次 App 让弹窗出现，再马上去「隐私与安全性」拉到底。
· 提示「已损坏，无法打开」：见上方【安装】第 2 步，拖进「应用程序」后按 ⌘空格 搜「终端」回车打开，粘贴下面这行回车就会自动放行并打开：
  xattr -cr "/Applications/双子猫娘.app" && echo "✅ 放行成功，正在打开双子猫娘…" && open "/Applications/双子猫娘.app"
· 她不见了：点顶部菜单栏的小图标 → 重置桌宠位置到右下角。
  别的软件全屏时她会自动躲起来，在 设置 → 桌面与互动 里可以关掉。
· 点她没反应：点菜单栏小图标，点「解除位置穿透锁定」。
· AI 跑完没叫你：看设置里是不是「已接上」（Antigravity 若提示插件被关掉了就点「打开」），再把 AI 对话关掉重开。Codex 要在 /hooks 或 设置 → Hooks 里点信任。不到 10 秒的快活默认只冒气泡不出声；想先试听声音可去 设置 → 声音与语音 → 高级设置 点试播。
  除 Claude Code 和 Antigravity 外，其他几家只做过模拟测试，不灵请告诉我。
· 电脑变卡：点顶部菜单栏小图标 →「简洁模式」，或在 3D 房间右键点她 → 底栏「简洁模式」一键省电，也可在 设置 → 外观与模型 选画质「省电」/「简洁模式」。
更详细的手册：
https://github.com/solomonzhao2-cyber/gemini-neko-pet/blob/main/docs/guide/MANUAL.md

【遇到问题怎么反馈】
请先点「设置 → 关于 → 复制诊断信息」（已脱敏，不含密钥、聊天内容和本机路径），连同问题说明和截图一起反馈。
软件打不开时，也可手动附上：~/Library/Application Support/GeminiNekoPet/events.log
若遇闪退，崩溃报告在 ~/Library/Logs/DiagnosticReports/GeminiNekoPet-*.ips（含本机用户名路径，分享前请手动打码）。

【免责声明】
这是个人做的免费测试版，按现状提供，不保证没有问题。在法律允许的范围内，因使用它造成的损失，作者不承担责任。
提醒可能漏掉或出错，重要的任务请自己再看一眼。
聊天内容由你选的 AI 生成，可能不准确，费用由你和那家公司结算。

【说明】
免费的非官方同人作品，与 Google、Anthropic、OpenAI、腾讯、字节跳动、阿里巴巴无关，请勿售卖。
角色设计：ZipZipPipe；Gemini 的骨骼与脸部：iswhater；GPT 的 3D 模型改自 nanf4679-NAV 的白龙娘。
完整署名见「致谢与许可.txt」。

双子猫娘
================

需要：macOS 14 或更新，苹果芯片和 Intel 的 Mac 都可以（Intel 版还没在真机上试过，有问题欢迎反馈）。

【安装】
1. 把 双子猫娘.app 拖进「应用程序」文件夹。
2. 双击打开。第一次会弹窗说「Apple 无法验证」，这是因为没有办苹果的付费认证。
   在弹窗里点「完成」（不要点「移到废纸篓」），
   再打开「系统设置 → 隐私与安全性」，拉到底，点「仍要打开」。只需要做一次。
3. 她会出现在桌面上，菜单栏也有图标。右键点她，就能打开功能面板。

【聊天（可选）】
右键 → 聊一句，按提示选一家 AI，粘贴你自己的密钥。
不接也能玩，其它功能都不需要。

【让她在 Claude Code 跑完时提醒你（可选）】
先打开一次双子猫娘，再在终端运行（会先自动备份你的 Claude Code 设置）：
~/Library/Application\ Support/GeminiNekoPet/connect/scripts/install_claude_hook.sh --apply
取消接入：把最后的 --apply 换成 --uninstall。卸载之前请先取消接入。

【让她在 Codex 跑完时提醒你（可选）】
同样先打开一次双子猫娘，再在终端运行：
~/Library/Application\ Support/GeminiNekoPet/connect/scripts/install_codex_hook.sh --apply
然后打开 Codex，输入 /hooks，把新加的几条设为信任（桌面版在 设置 → Hooks），不点信任不会生效。
取消接入：把最后的 --apply 换成 --uninstall。

【让她在 Antigravity 跑完时提醒你（可选）】
先打开一次双子猫娘，再在终端运行这两行，下一轮对话开始生效：
mkdir -p ~/.gemini/config/plugins
cp -R ~/Library/Application\ Support/GeminiNekoPet/connect/plugin ~/.gemini/config/plugins/gemini-neko-pet
取消接入：删掉 ~/.gemini/config/plugins/gemini-neko-pet 这个文件夹。

【卸载】
接入过 Claude Code、Codex 或 Antigravity 的话，先按上面取消接入。
退出后把 App 拖进废纸篓。她的设置、记忆和聊天密钥存在下面这个文件夹，不想留就一起删掉：
~/Library/Application Support/GeminiNekoPet

【遇到问题怎么反馈】
请告诉我：Mac 型号、系统版本、当时在做什么，最好带一张截图。
不提醒、乱提醒的话，再附上这个文件（只记时间和事件类型，不记聊天和代码内容）：
~/Library/Application Support/GeminiNekoPet/events.log

【说明】
免费的非官方同人作品，与 Google 无关，请勿售卖。
角色设计：ZipZipPipe；骨骼与脸部：iswhater。
完整署名见「致谢与许可.txt」。

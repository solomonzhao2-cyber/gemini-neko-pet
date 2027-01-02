# 双子猫娘

简体中文 | [English](README.en.md)

住在 Mac 桌面上的猫娘。AI 写完代码，她会来叫你。

![在客厅沙发上](docs/images/liv_sofa.jpg)

> **这是测试版。** 功能能用，但还没在很多电脑上试过。遇到问题请[提个 issue](https://github.com/solomonzhao2-cyber/gemini-neko-pet/issues/new/choose)，点一下「设置 → 关于 → 复制诊断信息」贴进去，再配一句说明或截图就行。

## 她会做什么

**AI 跑完来叫你。** 支持 Claude Code、Antigravity，以及 Codex、WorkBuddy、Trae（国内版）、CodeBuddy、Qoder（含国内版）（后 5 家目前为**测试中**，暂仅过模拟测试）。任务完成、等你确认、出错，提醒各不一样；点一下气泡，就回到对应的对话或窗口。

<img src="docs/images/alert.png" width="420" alt="完成提醒气泡">

**有自己的家。** 客厅和卧室两个 3D 房间。在客厅，AI 干活时她也坐到书桌前，闲下来就窝沙发、伸懒腰；在卧室，她坐在电竞桌前打游戏，输了还会捶桌，困了就换睡衣上床。

| 客厅书桌 | 卧室电竞桌 | 睡觉 |
|---|---|---|
| ![书桌](docs/images/liv_desk.jpg) | ![电竞桌](docs/images/bed_game.jpg) | ![睡觉](docs/images/bed_sleep.jpg) |

**四个角色，三种样子。** Gemini（双子猫娘）活泼，Claude（大小姐）沉稳，GPT（白龙娘）安静，**大肥鱼（DeepSeek 鲸娘）**呆萌爱干饭，说话口吻与打盹作息各不一样，4 位角色配齐 **52 条独立本地语音**（默认只响轻量提示音，角色语音默认关闭免得在办公室突然出声，可在「设置 → 声音与语音」里打开；不到 10 秒的短任务默认只冒气泡不出声，可去「声音与语音 → 高级设置」试听）。每个人都能选 **3D、Q 版动画版或简洁模式**，在「设置 → 外观与模型」里随心切换。

![四角色与专属投喂彩蛋](docs/images/cast_treats.jpg)

**能陪你玩，也能投喂。**
- **Q 版动画版**：会自主小范围散步、按性格打盹并在来消息时惊醒，自带 3 个全员通用日常动作（伸懒腰 / 捧脸看你 / 哼小曲）和各自 3 个招牌动作；右键可玩逗猫棒、毛线球、坐月亮、荡秋千，还能给**双子猫娘喂小鱼干**（4 口啃光舔爪、连喂解锁抱大鱼干、吃满 3 根揉圆肚拒收）或给**大肥鱼盛碗大米饭**（木饭铲添饭、4 口见底收碗、连喂解锁顶锅炫饭、吃满 3 碗吃撑求饶）。
- **3D 模式**：可在客厅与卧室间自由走动、打游戏、换睡衣上床，也能切到透明桌面陪伴并互动摸头/投喂。
- 默认每 45 分钟有一次轻柔久坐提醒（自动消散不留角标），不想开可在「设置 → 伴侣与 AI → 休息提醒」关闭。

<img src="docs/images/panel.png" width="560" alt="右键面板">

**也可以很安静。** 嫌 3D 占地方、费电，点顶部菜单栏小图标 →「简洁模式」，或在 3D 房间右键点她 → 底栏「简洁模式」（也可在「设置 → 外观与模型」切换）：桌面上只留一张 Q 版小图，平时不动、有消息才蹦一下叫你，待机几乎不占 CPU，同样保留桌面小玩具与投喂互动。

**能聊天（可选）。** 用你自己的 AI 密钥，支持 Gemini、DeepSeek、OpenAI 和本地模型。密钥只存在你电脑上。

不收费，没有广告，没有账号。

## 安装

需要 macOS 14 或更新。

1. 到 [Releases](https://github.com/solomonzhao2-cyber/gemini-neko-pet/releases) 下载名字带 `mac.zip` 的安装包（例如 `gemini-neko-pet-0.4.0-mac.zip`，**别点页面绿色的 `Code → Download ZIP`**，那是源代码），解压后把里面的「双子猫娘.app」（带猫娘图标的程序，不是外层文件夹）拖进「应用程序」。
2. 双击打开。第一次系统会说「Apple 无法验证」，因为没有办苹果的付费认证。点「完成」（有的系统上叫「取消」，总之别点「移到废纸篓」），再去「系统设置 → 隐私与安全性」拉到底，点「仍要打开」。只需要做一次。
   - 如果系统直接弹「已损坏，无法打开，应移到废纸篓」：这同样是因为未公证包被浏览器加了下载隔离标记，不是没下完整。按 `⌘空格` 搜「终端」回车打开，粘贴下面这行回车就会自动放行并打开（若提示 `No such file`，说明还没把 `双子猫娘.app` 拖进「应用程序」）：
     ```bash
     xattr -cr "/Applications/双子猫娘.app" && echo "✅ 放行成功，正在打开双子猫娘…" && open "/Applications/双子猫娘.app"
     ```
3. 右键点她，打开功能面板。她没有程序坞（Dock）图标，别的软件全屏时也会自动躲起来，随时可以从屏幕顶部菜单栏找到她。

**第一次装、或者哪里卡住了，看[使用手册](docs/guide/MANUAL.md)**，里面有一步步的安装说明和常见问题。不放心的话，代码都在这里，可以自己编译（见下文）。

## 接上你的 AI 工具

右键点她 → 设置 → 伴侣与 AI，在你用的工具旁边点「接入」（设置页一键接入已不依赖苹果命令行工具）。Antigravity 默认不改设置（仅在插件被关掉点「打开」时，才会先备份再开启 `~/.gemini/config/config.json` 中对应开关）；其他几家都会先备份你原来的设置；同一个按钮可以取消。没装的工具不会单独列出来。

<img src="docs/images/connect.png" width="440" alt="设置里的接入按钮">

- **接完后请把已打开的 AI 对话关掉重开**（Claude Code 请重开已有对话；WorkBuddy、CodeBuddy、Qoder 要**完全退出再打开**才生效）。
- Codex 还差一步：在 Codex 里输入 `/hooks`，把新加的几条设为信任（桌面版在「设置 → Hooks」；升级或改过配置后也要重新信任一次）。改过 `CODEX_HOME` 的话按钮找不到它，请用下面的命令行。
- Trae 接完要重启，再到它的「设置 → Hooks」里确认新加的配置是启用的。如果那里开了「导入 CLAUDE 中的 Hooks 配置」，Claude Code 和 Trae 只接一个就行，不然会提醒两遍。
- **卸载 App 前**：到「设置 → 关于」点「卸载前一键清理」，自动取消全部接入并关闭开机自启。

<details>
<summary>想用命令行接入（支持 Claude Code / Codex / WorkBuddy / Trae / CodeBuddy / Qoder（含国内版）与自定义 CODEX_HOME，需苹果命令行工具；Antigravity 请在设置页一键接入）</summary>

先打开一次双子猫娘，再运行（取消接入：把 `--apply` 换成 `--uninstall`；加 `--dry-run` 仅预览）：

```bash
# Claude Code（默认）
"$HOME/Library/Application Support/GeminiNekoPet/connect/scripts/install_claude_hook.sh" --apply

# Codex（自定义目录可在前面加 CODEX_HOME=/你的目录）
CODEX_HOME="$HOME/.codex" "$HOME/Library/Application Support/GeminiNekoPet/connect/scripts/install_codex_hook.sh" --apply

# 其他工具：用 --tool 指定 workbuddy / trae / codebuddy / qoder / qoder-cn
"$HOME/Library/Application Support/GeminiNekoPet/connect/scripts/install_claude_hook.sh" --tool trae --apply
```

</details>

## 隐私

- AI 工具的事件只在本机传递，不联网、不上传。
- 只有你主动聊天时，内容才会发给你自己选的那家 AI。
- 日志只记时间和事件类型，不记聊天和代码内容。
- 设置、记忆和密钥都在 `~/Library/Application Support/GeminiNekoPet`，不想留就删掉这个文件夹。

## 已知问题

- Intel 版已经打包，但没在真机上试过。
- Codex、WorkBuddy、Trae、CodeBuddy、Qoder 只做过模拟测试，没在真的软件里跑过。其中 WorkBuddy 没有公开的官方说明，最没把握。欢迎反馈真实情况。
- 房间开着时大约占 600 多 MB 内存。
- 目前只有 Mac 版。想要 Windows 版的话，请在 issue 里说一声。

## 自己编译

只需要命令行工具，不用装完整的 Xcode：

```bash
xcode-select --install   # 装过可跳过
./scripts/build_app.sh
open dist/GeminiNekoPet.app
```

3D 模型和动作文件较大，不在源码仓库里（发布安装包内置直读，不会往你的数据目录复制双份）。自己编译需要 3D 时，可从 Releases 压缩包里的 `双子猫娘.app/Contents/Resources/vrm_bundle/` 复制 `models` 和 `animations` 到 `~/Library/Application Support/GeminiNekoPet/vrm/`；没有模型时会显示 2D 立绘。

改完代码跑 `./scripts/check.sh`，会检查语法、单元测试和打包。

| 目录 | 内容 |
|---|---|
| `app/` | Swift 程序，只负责窗口、状态和提醒 |
| `assets/vrm_web/` | 3D 人物、动作和房间（Three.js） |
| `plugin/`、`scripts/install_*` | 与 AI 工具的接入 |
| `scripts/` | 编译、检查和打包 |

## 免责声明

- **这是个人做的免费测试版，按现状提供，不保证没有问题。** 在法律允许的范围内，因使用它造成的损失，作者不承担责任。
- **提醒可能漏掉或出错。** 重要的任务请自己再看一眼，不要只靠她。
- **接入 AI 工具会修改那个工具的设置文件。** 改之前会自动备份（Antigravity 默认不改设置，仅在插件被手动关闭点「打开」时先备份再改 `~/.gemini/config/config.json` 对应开关），随时可以取消。
- **聊天内容由你选的 AI 生成**，可能不准确，不能当作医疗、法律或投资建议。产生的费用由你和那家公司结算。
- **非官方作品**，与 Google、Anthropic、OpenAI、DeepSeek、腾讯、字节跳动、阿里巴巴都没有关系，也没有得到它们的认可。

## 许可与致谢

**免费的非官方同人作品，与 Google、Anthropic、OpenAI、DeepSeek 没有任何关系。**「Gemini」是 Google LLC 的商标，「Claude」是 Anthropic 的商标，「GPT」是 OpenAI 的商标，「DeepSeek」是深度求索的商标。

- **代码**：[MIT](LICENSE)。
- **角色模型、立绘和截图**：[CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/)。要署名，**不能商用**，改编后用同样的协议。角色设计 [ZipZipPipe](https://space.bilibili.com/4168597)，Gemini 的骨骼与脸部 [iswhater](https://github.com/iswhater/gemini-neko-live2d)，GPT 的 3D 模型改自 [nanf4679-NAV 的白龙娘](https://github.com/nanf4679-NAV/bailong-3d)（CC BY 4.0），大肥鱼的 3D 模型改自 [ニケ / tegnike/deepseek-chan-vrm](https://github.com/tegnike/deepseek-chan-vrm)（原设上善无形「溟月」/ ZipZipPipe，CC BY-NC-SA 4.0）。安装包里含这些素材，所以**整个安装包也不能商用**。
- 身体网格、2D 立绘和窗景由 AI 生成；代码也大量借助 AI 编写。
- 动作与开源组件的完整署名见 [CREDITS](assets/CREDITS.txt)。

如果你是素材的权利人，觉得哪里不妥，请提 issue，会尽快处理。

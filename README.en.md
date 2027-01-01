# Gemini Neko Pet (双子猫娘)

[简体中文](README.md) | English

A catgirl who lives on your Mac desktop and calls you when your AI coding agent is done.

![On the living room sofa](docs/images/liv_sofa.jpg)

> **This is a test release, and the app's interface is in Chinese only for now.** If you'd like an English version, please [open an issue](https://github.com/solomonzhao2-cyber/gemini-neko-pet/issues/new/choose).

## What she does

- **Tells you when your agent finishes, needs approval, or hits an error.** Works with Claude Code and Antigravity, plus beta support for Codex, WorkBuddy, Trae (China edition), CodeBuddy and Qoder (global & China editions) (simulated tests only so far). Click the bubble to go back to that conversation or window.
- **Has her own 3D living room and bedroom.** She sits at her desk while your agent works, plays games, and changes into pajamas to sleep.
- **Four characters, three styles.** Gemini, Claude, GPT, and **Big Fat Fish (DeepSeek whale-maid / 大肥鱼)**, each with her own personality, sleep rhythm, and **52 bundled local voice lines** across all 4 characters (light notification chimes are on by default; character voices are off by default to stay office-friendly and can be enabled under 设置 → 声音与语音; short tasks under 10s show a bubble without sound). Switch between 3D, chibi animation, and simple mode under 设置 (Settings) → 外观与模型 (Appearance).
- **Keeps you company & treat mini-animations.** In chibi animation mode, characters stroll around autonomously, nap and wake up startled when alerts arrive, play shared daily motions (stretch, peek, hum) plus signature moves, and support desktop toys (feather wand, yarn ball, moon seat, swing) as well as special treat flows — feed **Gemini roasted fish snacks** (4 visible bites, paw-lick finish, jumbo golden fish combo, 3-snack tummy-full refusal) or serve **Big Fat Fish bowls of rice** (wooden paddle scoop-in, 4 visible bites, pot-on-head combo, 3-bowl full refusal). 3D mode offers interactive living room & bedroom scenes plus desktop float, and gentle sedentary reminders every 45 minutes by default (toggle under 设置 → 伴侣与 AI → 休息提醒).
- **Has a low-power mode.** Switch via 设置 (Settings) → 外观与模型 (Appearance) → 简洁模式 (Simple mode), the right-click bottom bar in the 3D room, or the menu bar icon: a small still illustration that only moves when there is something to tell you.
- **Can chat (optional)** with your own API key: Gemini, DeepSeek, OpenAI or a local model. The key stays on your Mac.

No charge, no ads, no account. Agent events stay on your Mac. Chat messages go only to the AI provider you choose.

## Install

Requires macOS 14 or later.

1. Download the `mac.zip` file from [Releases](https://github.com/solomonzhao2-cyber/gemini-neko-pet/releases) (**do not** click the green `Code → Download ZIP` button — that is source code), unzip it, and drag `双子猫娘.app` (the app bundle itself, not the outer folder) into Applications.
2. Open it. macOS will say Apple could not verify it, because the app is not notarized. Click **Done** (or **Cancel**), not **Move to Trash**, then go to **System Settings → Privacy & Security**, scroll down, and click **Open Anyway**.
   - If macOS says the app is **damaged and can't be opened**, it is usually the browser download quarantine flag on an unnotarized build rather than a corrupt download. Open Terminal and run `xattr -cr "/Applications/双子猫娘.app" && echo 'Done. Opening Gemini Neko Pet...' && open "/Applications/双子猫娘.app"` (if it says `No such file`, drag `双子猫娘.app` into `/Applications` first).
   - She has no Dock icon and hides automatically while another app is full-screen; you can always reach her from the top menu bar.
3. To connect an agent, right-click her → 设置 (Settings) → 伴侣与 AI (Companion & AI) → 接入 (Connect) (no Xcode Command Line Tools required), then restart the agent. In Codex, also run `/hooks` (or Settings → Hooks in Codex Desktop) and trust the new entries (and re-trust after upgrading or changing config); if you use a custom `CODEX_HOME`, run the bundled CLI script `install_codex_hook.sh --apply` under `~/Library/Application Support/GeminiNekoPet/connect/scripts/`. In Trae, check that the new entries are enabled under Settings → Hooks (if "Import hooks from CLAUDE" is enabled, connect either Claude Code or Trae, not both, to avoid duplicate alerts).

Before deleting the app, run 设置 (Settings) → 关于 (About) → 卸载前一键清理 (One-click Pre-uninstall Cleanup) to disconnect all agents and disable Launch at Login (if you connected a custom `CODEX_HOME` via CLI, run `install_codex_hook.sh --uninstall` separately). If you already deleted the app, see [MANUAL.md (Chinese)](docs/guide/MANUAL.md) or restore the **earliest** `.bak.` backup (created before connecting) next to each agent's config file (or remove the file if no backup existed beforehand).

Known limits: the Intel build is untested, every agent except Claude Code and Antigravity has only been tested with simulated events, and the 3D room uses a little over 600 MB of memory. If something fails, open 设置 (Settings) → 关于 (About) → 复制诊断信息 (Copy Diagnostics) to paste a redacted summary into an issue.

## Disclaimer

- This is a free personal project, provided as is, without warranty. To the extent permitted by law, the author is not liable for any loss caused by using it.
- Alerts can be missed or wrong. Check important tasks yourself.
- Connecting an agent changes its settings. The settings file is backed up first (Antigravity leaves settings untouched unless its plugin was manually disabled, in which case clicking Open backs up and re-enables only our entry in `~/.gemini/config/config.json`).
- Chat replies are AI-generated and may be inaccurate. Any API costs are between you and the provider.
- This is unofficial fan work. It is not affiliated with or endorsed by Google, Anthropic, OpenAI, DeepSeek, Tencent, ByteDance or Alibaba. "Gemini" is a trademark of Google LLC, "Claude" of Anthropic, "GPT" of OpenAI, and "DeepSeek" of DeepSeek.

## License and credits

- **Code:** [MIT](LICENSE).
- **Character model, illustrations and screenshots:** [CC BY-NC-SA 4.0](https://creativecommons.org/licenses/by-nc-sa/4.0/), so the packaged app may not be used commercially. Character design by [ZipZipPipe](https://space.bilibili.com/4168597); Gemini rig and face by [iswhater](https://github.com/iswhater/gemini-neko-live2d); the GPT 3D model is adapted from [Bailong 3D by nanf4679-NAV](https://github.com/nanf4679-NAV/bailong-3d) (CC BY 4.0); the Big Fat Fish (大肥鱼) 3D model is adapted from [tegnike/deepseek-chan-vrm](https://github.com/tegnike/deepseek-chan-vrm) (original character by 上善无形 / maid design by ZipZipPipe, CC BY-NC-SA 4.0).
- The body mesh, 2D illustrations and window scenery were made with AI, and much of the code was written with AI. Full credits are in [CREDITS](assets/CREDITS.txt).

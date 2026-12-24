#!/bin/sh
# WHY-NOT: 猫娘人设严禁靠重命名 rules/AGENTS.md 实现开关，且绝不可污染代码、注释、commit message 或技术文档；
# 本脚本按需读取本地开关文件，严格按 SessionStart protojson 契约输出 injectSteps 或 {} 并 exit 0。

FLAG_FILE="${NEKO_PERSONA_FLAG_PATH:-$HOME/Library/Application Support/GeminiNekoPet/persona_enabled}"

# 读尽 stdin，防止上游管道触发 SIGPIPE
/bin/cat >/dev/null 2>&1 || true

ENABLED="0"
if [ -r "$FLAG_FILE" ]; then
  VALUE="$(/bin/cat "$FLAG_FILE" 2>/dev/null | /usr/bin/tr -d ' \t\r\n')"
  if [ "$VALUE" = "1" ] || [ "$VALUE" = "true" ]; then
    ENABLED="1"
  fi
fi

if [ "$ENABLED" = "1" ]; then
  /usr/bin/printf '{"injectSteps":[{"systemMessage":{"systemMessage":"【可选口吻设置】在与用户直接交流的自然语言对话中，可以使用轻快、亲切、略带元气猫娘风格（如偶尔使用「喵～」）的中文口吻回复；但必须严格保持专业与准确，严禁将猫娘口癖或拟人化语气写入任何源代码、代码注释、标识符、配置文件、Git commit message、测试断言或正式技术文档中。"}}]}\n'
else
  /usr/bin/printf '{}\n'
fi

exit 0

#!/bin/sh
# WHY-NOT: Antigravity / Claude Code Hook 同步阻塞且 stdout 严格 protojson 解析：
# 1) 必须读尽 stdin（防上游 SIGPIPE）、全绝对路径调用外部命令、严格只向 stdout 输出 {} 并 exit 0；
# 2) 固定走短路径 Unix Socket（不依赖 $PLUGIN_DATA），超时压在毫秒级；
# 3) 离线且非 Stop（或未开启离线兜底/子智能体）时直接 /bin/cat >/dev/null 秒退，零临时文件与零解析开销；
# 4) 在线且无需离线 Stop 兜底（99% 默认路径）直接管道喂给 curl --data-binary @-（并附 X-Neko-Event 头兼容空 stdin），彻底零落盘；
#    仅当显式开启离线 Stop 兜底时才用 mktemp 落盘以供连接失败后走 /usr/bin/plutil 过滤，消灭 ARG_MAX 崩溃与截断；
# 5) Stop 连不上桌宠时默认静默；仅当 offline_fallback_enabled == 1 时用系统原生 /usr/bin/plutil
#    过滤非终态/取消/子智能体后后台 afplay 兜底，且彻底重定向 stdin/stdout/stderr 防管道阻塞主循环。

EVENT_ARG="${1:-}"

# Layer 0：显式静默协议（零子进程开销）
# NEKO_SILENT=1/true：彻底静默，排空 stdin 后 0ms 返回 {}；
# NEKO_SILENT=0/false：逃生阀，跳过跨工具/无头自动静默（仍保留原生子智能体过滤）。
FORCE_NOTIFY="0"
case "${NEKO_SILENT:-}" in
  1|true|TRUE|yes|YES)
    /bin/cat >/dev/null 2>&1 || true
    /usr/bin/printf '{}\n'
    exit 0
    ;;
  0|false|FALSE|no|NO)
    FORCE_NOTIFY="1"
    ;;
esac

HOOK_PID="$$"
APP_SUPPORT_DIR="$HOME/Library/Application Support/GeminiNekoPet"
SOCK_PATH="${NEKO_SOCK_PATH:-$APP_SUPPORT_DIR/neko.sock}"
OFFLINE_FLAG_PATH="${NEKO_OFFLINE_FALLBACK_FLAG_PATH:-$APP_SUPPORT_DIR/offline_fallback_enabled}"
AFPLAY_BIN="${NEKO_AFPLAY_BIN:-/usr/bin/afplay}"
PLUTIL_BIN="${NEKO_PLUTIL_BIN:-/usr/bin/plutil}"
FALLBACK_SOUND="${NEKO_FALLBACK_SOUND:-/System/Library/Sounds/Glass.aiff}"
# 零子进程透传来源 IDE / 终端标识，供点击气泡切回及前台静音门控使用
SOURCE_APP="${NEKO_SOURCE_APP:-${__CFBundleIdentifier:-${TERM_PROGRAM:-}}}"

# 零子进程判断 Antigravity 原生子智能体（严格仅表示原生子智能体，绝不与跨工具静默混用）
IS_SUBAGENT="0"
if [ -n "${ANTIGRAVITY_CONVERSATION_ID:-}" ] && [ -n "${ANTIGRAVITY_ROOT_CONVERSATION_ID:-}" ] && [ "$ANTIGRAVITY_CONVERSATION_ID" != "$ANTIGRAVITY_ROOT_CONVERSATION_ID" ]; then
  IS_SUBAGENT="1"
fi

# Layer 1：零子进程采集跨工具运行期环境变量标记（由桌宠侧结合精确 agent 做交叉判定，绝不误杀自身）
HAS_CLAUDE_ENV="0"
if [ -n "${CLAUDECODE:-}" ] || [ -n "${CLAUDE_CODE_ENTRYPOINT:-}" ]; then
  HAS_CLAUDE_ENV="1"
fi
HAS_AGY_AGENT_ENV="0"
if [ -n "${ANTIGRAVITY_AGENT:-}" ] || [ -n "${ANTIGRAVITY_CONVERSATION_ID:-}" ]; then
  HAS_AGY_AGENT_ENV="1"
fi
ENV_MARKERS=""
if [ "$HAS_CLAUDE_ENV" = "1" ]; then
  ENV_MARKERS="claude"
fi
if [ "$HAS_AGY_AGENT_ENV" = "1" ]; then
  if [ -n "$ENV_MARKERS" ]; then
    ENV_MARKERS="${ENV_MARKERS},agy_agent"
  else
    ENV_MARKERS="agy_agent"
  fi
fi

# 统一推送到桌宠 Unix Socket，避免多分支漏透传 Header（$1: silent|code，$2: curl --data-binary 参数）
post_event_to_pet() {
  _mode="$1"
  _data_arg="$2"
  if [ "$_mode" = "code" ]; then
    /usr/bin/curl -sS \
      --unix-socket "$SOCK_PATH" \
      --connect-timeout 0.15 \
      --max-time 0.65 \
      -H "Content-Type: application/json" \
      -H "Expect:" \
      -H "X-Neko-Event: $EVENT_ARG" \
      -H "X-Neko-Source-App: $SOURCE_APP" \
      -H "X-Neko-Is-Subagent: $IS_SUBAGENT" \
      -H "X-Neko-Force-Notify: $FORCE_NOTIFY" \
      -H "X-Neko-Hook-PID: $HOOK_PID" \
      -H "X-Neko-Env-Markers: $ENV_MARKERS" \
      -o /dev/null \
      -w '%{http_code}' \
      --data-binary "$_data_arg" \
      http://x/event 2>/dev/null || echo "000"
  else
    /usr/bin/curl -sS \
      --unix-socket "$SOCK_PATH" \
      --connect-timeout 0.15 \
      --max-time 0.65 \
      -H "Content-Type: application/json" \
      -H "Expect:" \
      -H "X-Neko-Event: $EVENT_ARG" \
      -H "X-Neko-Source-App: $SOURCE_APP" \
      -H "X-Neko-Is-Subagent: $IS_SUBAGENT" \
      -H "X-Neko-Force-Notify: $FORCE_NOTIFY" \
      -H "X-Neko-Hook-PID: $HOOK_PID" \
      -H "X-Neko-Env-Markers: $ENV_MARKERS" \
      -o /dev/null \
      --data-binary "$_data_arg" \
      http://x/event >/dev/null 2>&1 || true
  fi
}

# 零子进程检查离线兜底开关（兼容无尾随换行符的标志文件，如手工 printf '1'）
OFFLINE_ENABLED="0"
if [ -r "$OFFLINE_FLAG_PATH" ]; then
  RAW_FLAG=""
  if IFS= read -r RAW_FLAG < "$OFFLINE_FLAG_PATH" 2>/dev/null || [ -n "$RAW_FLAG" ]; then
    case "$RAW_FLAG" in
      1|1[[:space:]]*) OFFLINE_ENABLED="1" ;;
    esac
  fi
fi

# 离线快路径：Socket 不存在，且不需要跑离线 Stop 兜底 -> 直接排空 stdin 秒退，零 mktemp / 零内存缓冲 / 零 SIGPIPE
SOCK_EXISTS=0
[ -S "$SOCK_PATH" ] && SOCK_EXISTS=1

NEED_OFFLINE_STOP=0
if [ "$EVENT_ARG" = "Stop" ] && [ "$IS_SUBAGENT" != "1" ] && [ "$OFFLINE_ENABLED" = "1" ] && [ -x "$AFPLAY_BIN" ] && [ -r "$FALLBACK_SOUND" ]; then
  NEED_OFFLINE_STOP=1
fi

if [ "$SOCK_EXISTS" -eq 0 ] && [ "$NEED_OFFLINE_STOP" -eq 0 ]; then
  /bin/cat >/dev/null 2>&1 || true
  /usr/bin/printf '{}\n'
  exit 0
fi

# 在线零落盘快路径：桌宠在线且无需离线 Stop 兜底（99% 默认场景）直接管道直传 curl，彻底不把回复原文写到磁盘；
# 若 curl 连接失败或服务端提前拒收，再排空剩余 stdin 防上游 SIGPIPE。
if [ "$SOCK_EXISTS" -eq 1 ] && [ "$NEED_OFFLINE_STOP" -eq 0 ]; then
  post_event_to_pet "silent" "@-"
  /bin/cat >/dev/null 2>&1 || true
  /usr/bin/printf '{}\n'
  exit 0
fi

# 仅在显式开启离线 Stop 兜底时才落盘临时文件（供在线推送失败返回 000 后做原生 plutil 过滤，无 ARG_MAX / 无截断）
TMP_BASE="${TMPDIR:-}"
TMP_BASE="${TMP_BASE%/}"
FALLBACK_TMP_DIR="${NEKO_FALLBACK_TMPDIR:-/tmp}"
FALLBACK_TMP_DIR="${FALLBACK_TMP_DIR%/}"
[ -z "$FALLBACK_TMP_DIR" ] && FALLBACK_TMP_DIR="/tmp"

PAYLOAD_FILE=""
cleanup_payload() {
  if [ -n "$PAYLOAD_FILE" ] && [ -e "$PAYLOAD_FILE" ]; then
    /bin/rm -f "$PAYLOAD_FILE" 2>/dev/null || true
  fi
}
trap cleanup_payload EXIT HUP INT TERM

if [ -n "$TMP_BASE" ]; then
  PAYLOAD_FILE="$(/usr/bin/mktemp "$TMP_BASE/neko-dispatch.XXXXXX" 2>/dev/null || true)"
fi
if [ -z "$PAYLOAD_FILE" ] && [ "$TMP_BASE" != "$FALLBACK_TMP_DIR" ]; then
  PAYLOAD_FILE="$(/usr/bin/mktemp "$FALLBACK_TMP_DIR/neko-dispatch.XXXXXX" 2>/dev/null || true)"
fi

# 区分“桌宠真正离线（http_code=000）”与“桌宠在线返回 HTTP 响应（含 200 / 400 超限包）”，
# 防止在线桌宠拒收 >64KB 报文返回 400 时被误判为离线触发 afplay 绕过静音策略。
PET_ONLINE=0
if [ -n "$PAYLOAD_FILE" ]; then
  /bin/cat > "$PAYLOAD_FILE" 2>/dev/null || true
  if [ "$SOCK_EXISTS" -eq 1 ]; then
    HTTP_CODE="000"
    if [ -s "$PAYLOAD_FILE" ]; then
      HTTP_CODE="$(post_event_to_pet "code" "@$PAYLOAD_FILE")"
    elif [ -n "$EVENT_ARG" ]; then
      HTTP_CODE="$(/usr/bin/printf '{"event":"%s"}' "$EVENT_ARG" | post_event_to_pet "code" "@-")"
    fi
    if [ -n "$HTTP_CODE" ] && [ "$HTTP_CODE" != "000" ]; then
      PET_ONLINE=1
    fi
  fi
elif [ "$SOCK_EXISTS" -eq 1 ]; then
  # WHY-NOT: TMPDIR 与 /tmp 均不可写（只读沙盒）时，绝不能丢掉 stdin 改发驼峰空壳 {"hookEventName":...}，
  # 否则会被 AgentKind.detect 错认成 Antigravity 且全塌缩到 "default"；
  # 在线分支改由 curl --data-binary @- 管道直传，若连接失败或服务端提前拒收再排空剩余 stdin 防上游 SIGPIPE。
  HTTP_CODE="$(post_event_to_pet "code" "@-")"
  /bin/cat >/dev/null 2>&1 || true
  if [ -n "$HTTP_CODE" ] && [ "$HTTP_CODE" != "000" ]; then
    PET_ONLINE=1
  fi
else
  /bin/cat >/dev/null 2>&1 || true
fi

# 从文件直接提取顶层 JSON 字段（原生 /usr/bin/plutil，零 Python/CLT 依赖、零 ARG_MAX；失败返回空串以 fail-open）
# WHY-NOT: macOS 14/15 的 plutil 在 key 不存在时会把 "Could not extract value..." 写到 stdout 并返回非零；
# 必须先校验退出码，仅当 rc == 0 时输出，严禁透传非零时的 stdout（否则 ERR_TEXT 会捕获报错串而跳过全部过滤）。
extract_json_field_file() {
  _file="$1"
  _key="$2"
  _val=""
  if _val="$("$PLUTIL_BIN" -extract "$_key" raw -o - "$_file" 2>/dev/null)"; then
    /usr/bin/printf '%s' "$_val"
  fi
  return 0
}

# Stop 连不上桌宠时默认静默；仅当用户显式开启离线兜底且非静音（offline_fallback_enabled == 1）时才走过滤后 afplay
if [ "$PET_ONLINE" -eq 0 ] && [ "$NEED_OFFLINE_STOP" -eq 1 ]; then
  SHOULD_RING="1"
  if [ -n "$PAYLOAD_FILE" ] && [ -s "$PAYLOAD_FILE" ] && [ -x "$PLUTIL_BIN" ]; then
    # 先校验顶层 JSON 合法性，非法 JSON 或工具异常一律 fail-open 放行不误吞
    # WHY-NOT: 不用 plutil -lint（新版 macOS 对合法 JSON 报错），也不用 -o /dev/null（macOS 15 上会试图在 /dev 建原子临时文件而失败）；
    # 改用直读文件 + -o - 输出到 stdout 再丢弃，跨 macOS 14/15/26/27 稳定一致。
    if "$PLUTIL_BIN" -convert json -o - "$PAYLOAD_FILE" >/dev/null 2>&1; then
      JSON_SUB="$(extract_json_field_file "$PAYLOAD_FILE" "isSubagent")"
      [ -z "$JSON_SUB" ] && JSON_SUB="$(extract_json_field_file "$PAYLOAD_FILE" "is_subagent")"
      if [ "$JSON_SUB" = "true" ] || [ "$JSON_SUB" = "1" ]; then
        SHOULD_RING="0"
      fi

      if [ "$SHOULD_RING" = "1" ]; then
        AGY_EVT="$(extract_json_field_file "$PAYLOAD_FILE" "hookEventName")"
        SNAKE_EVT="$(extract_json_field_file "$PAYLOAD_FILE" "hook_event_name")"
        RAW_EVT="$AGY_EVT"
        [ -z "$RAW_EVT" ] && RAW_EVT="$SNAKE_EVT"
        [ -z "$RAW_EVT" ] && RAW_EVT="$(extract_json_field_file "$PAYLOAD_FILE" "event")"
        case "$RAW_EVT" in
          SubagentStop|subagentstop|subagent_stop|subagent-stop) SHOULD_RING="0" ;;
        esac

        # 与在线 Layer 1 一致：未显式强制放行（NEKO_SILENT=0）时，离线兜底也静默跨工具嵌套调用
        if [ "$SHOULD_RING" = "1" ] && [ "$FORCE_NOTIFY" != "1" ]; then
          if [ -n "$AGY_EVT" ] && [ "$HAS_CLAUDE_ENV" = "1" ]; then
            SHOULD_RING="0"
          elif [ -z "$AGY_EVT" ] && [ -n "$SNAKE_EVT" ] && [ "$HAS_AGY_AGENT_ENV" = "1" ]; then
            SHOULD_RING="0"
          fi
        fi
      fi

      if [ "$SHOULD_RING" = "1" ]; then
        ERR_TEXT="$(extract_json_field_file "$PAYLOAD_FILE" "error")"
        [ -z "$ERR_TEXT" ] && ERR_TEXT="$(extract_json_field_file "$PAYLOAD_FILE" "errorMessage")"
        [ -z "$ERR_TEXT" ] && ERR_TEXT="$(extract_json_field_file "$PAYLOAD_FILE" "error_message")"

        REASON="$(extract_json_field_file "$PAYLOAD_FILE" "terminationReason")"
        [ -z "$REASON" ] && REASON="$(extract_json_field_file "$PAYLOAD_FILE" "termination_reason")"
        case "$REASON" in
          USER_CANCELED|USER_CANCELLED|user_canceled|user_cancelled)
            SHOULD_RING="0"
            ;;
          TERMINAL_CUSTOM_HOOK|terminal_custom_hook)
            if [ -z "$ERR_TEXT" ]; then
              SHOULD_RING="0"
            fi
            ;;
        esac

        # 与在线 PetStateStore 一致：无显式 error 时，fullyIdle == false 静默不响
        if [ "$SHOULD_RING" = "1" ] && [ -z "$ERR_TEXT" ]; then
          FULLY_IDLE="$(extract_json_field_file "$PAYLOAD_FILE" "fullyIdle")"
          [ -z "$FULLY_IDLE" ] && FULLY_IDLE="$(extract_json_field_file "$PAYLOAD_FILE" "fully_idle")"
          if [ "$FULLY_IDLE" = "false" ] || [ "$FULLY_IDLE" = "0" ]; then
            SHOULD_RING="0"
          fi
          # Claude Code 停下但后台子智能体还在跑，同样不算完成（仅 rc == 0 才读取 stdout，并去空白兼容冒号空格格式）
          _bg_raw=""
          if _bg_raw="$("$PLUTIL_BIN" -extract background_tasks json -o - "$PAYLOAD_FILE" 2>/dev/null)"; then
            BG_TASKS="$(/usr/bin/printf '%s' "$_bg_raw" | /usr/bin/tr -d ' \t\r\n')"
          else
            BG_TASKS=""
          fi
          case "$BG_TASKS" in
            *'"type":"subagent"'*|*'"type":"workflow"'*|*'"type":"teammate"'*) SHOULD_RING="0" ;;
          esac
        fi
      fi

      # 仅在仍拟响铃时才读常规 transcript 首行（复写临时文件走文件重定向，覆超长首行且零 ARG_MAX）
      if [ "$SHOULD_RING" = "1" ]; then
        TPATH="$(extract_json_field_file "$PAYLOAD_FILE" "transcriptPath")"
        [ -z "$TPATH" ] && TPATH="$(extract_json_field_file "$PAYLOAD_FILE" "transcript_path")"
        if [ -n "$TPATH" ] && [ -f "$TPATH" ] && [ -r "$TPATH" ]; then
          /usr/bin/head -c 262144 "$TPATH" 2>/dev/null | /usr/bin/head -n 1 > "$PAYLOAD_FILE" 2>/dev/null || true
          if [ -s "$PAYLOAD_FILE" ]; then
            STEP_IDX="$(extract_json_field_file "$PAYLOAD_FILE" "step_index")"
            STEP_TYPE="$(extract_json_field_file "$PAYLOAD_FILE" "type")"
            if [ "$STEP_IDX" = "0" ] && [ "$STEP_TYPE" = "SYSTEM_MESSAGE" ]; then
              SHOULD_RING="0"
            fi
          fi
        fi
      fi
    fi
  fi

  if [ "$SHOULD_RING" = "1" ]; then
    /usr/bin/nohup "$AFPLAY_BIN" "$FALLBACK_SOUND" </dev/null >/dev/null 2>&1 &
  fi
fi

/usr/bin/printf '{}\n'
exit 0

#!/bin/sh
# WHY-NOT: Antigravity Hook 同步阻塞且 stdout 严格 protojson 解析：
# 1) 必须读尽 stdin、全绝对路径调用外部命令、严格只向 stdout 输出 {} 并 exit 0；
# 2) 固定走短路径 Unix Socket（不依赖 $PLUGIN_DATA），超时压在毫秒级；
# 3) Stop 连不上桌宠时默认静默；仅当 offline_fallback_enabled == 1 时用系统原生 /usr/bin/plutil
#    （零 Python/CLT 依赖，绝不弹安装框且不被正文字符串误伤）过滤非终态/取消/子智能体后后台 afplay 兜底，
#    且彻底重定向 stdin/stdout/stderr，防止管道挂起阻塞主循环。

EVENT_ARG="${1:-}"
APP_SUPPORT_DIR="$HOME/Library/Application Support/GeminiNekoPet"
SOCK_PATH="${NEKO_SOCK_PATH:-$APP_SUPPORT_DIR/neko.sock}"
OFFLINE_FLAG_PATH="${NEKO_OFFLINE_FALLBACK_FLAG_PATH:-$APP_SUPPORT_DIR/offline_fallback_enabled}"
AFPLAY_BIN="${NEKO_AFPLAY_BIN:-/usr/bin/afplay}"
PLUTIL_BIN="${NEKO_PLUTIL_BIN:-/usr/bin/plutil}"
FALLBACK_SOUND="${NEKO_FALLBACK_SOUND:-/System/Library/Sounds/Glass.aiff}"
# 零子进程透传来源 IDE / 终端标识，供点击气泡切回及前台静音门控使用
SOURCE_APP="${NEKO_SOURCE_APP:-${__CFBundleIdentifier:-${TERM_PROGRAM:-}}}"

# 零子进程判断 Antigravity 子智能体（若环境同时提供当前/根会话 ID 且不相等）
IS_SUBAGENT="0"
if [ -n "${ANTIGRAVITY_CONVERSATION_ID:-}" ] && [ -n "${ANTIGRAVITY_ROOT_CONVERSATION_ID:-}" ] && [ "$ANTIGRAVITY_CONVERSATION_ID" != "$ANTIGRAVITY_ROOT_CONVERSATION_ID" ]; then
  IS_SUBAGENT="1"
fi

# 读尽 stdin，防止上游写端收到 SIGPIPE
PAYLOAD="$(/bin/cat 2>/dev/null || true)"

# 区分“桌宠真正离线（http_code=000）”与“桌宠在线返回 HTTP 响应（含 200 / 400 超限包）”，
# 防止在线桌宠拒收 >64KB 报文返回 400 时被误判为离线触发 afplay 绕过静音策略。
PET_ONLINE=0
if [ -S "$SOCK_PATH" ]; then
  HTTP_CODE="000"
  if [ -n "$PAYLOAD" ]; then
    HTTP_CODE="$(/usr/bin/printf '%s' "$PAYLOAD" | /usr/bin/curl -sS \
      --unix-socket "$SOCK_PATH" \
      --connect-timeout 0.15 \
      --max-time 0.65 \
      -H "Content-Type: application/json" \
      -H "X-Neko-Source-App: $SOURCE_APP" \
      -H "X-Neko-Is-Subagent: $IS_SUBAGENT" \
      -o /dev/null \
      -w '%{http_code}' \
      --data-binary @- \
      http://x/event 2>/dev/null || echo "000")"
  elif [ -n "$EVENT_ARG" ]; then
    HTTP_CODE="$(/usr/bin/printf '{"hookEventName":"%s"}' "$EVENT_ARG" | /usr/bin/curl -sS \
      --unix-socket "$SOCK_PATH" \
      --connect-timeout 0.15 \
      --max-time 0.65 \
      -H "Content-Type: application/json" \
      -H "X-Neko-Source-App: $SOURCE_APP" \
      -H "X-Neko-Is-Subagent: $IS_SUBAGENT" \
      -o /dev/null \
      -w '%{http_code}' \
      --data-binary @- \
      http://x/event 2>/dev/null || echo "000")"
  fi
  if [ -n "$HTTP_CODE" ] && [ "$HTTP_CODE" != "000" ]; then
    PET_ONLINE=1
  fi
fi

# 提取顶层 JSON 字段（原生 /usr/bin/plutil，零 Python/CLT 依赖；键缺失或解析失败返回空串以 fail-open）
extract_json_field() {
  _json="$1"
  _key="$2"
  /usr/bin/printf '%s' "$_json" | "$PLUTIL_BIN" -extract "$_key" raw -o - - 2>/dev/null || true
}

# Stop 连不上桌宠时默认静默；仅当用户显式开启离线兜底且非静音（offline_fallback_enabled == 1）时才走过滤后 afplay
if [ "$PET_ONLINE" -eq 0 ] && [ "$EVENT_ARG" = "Stop" ] && [ "$IS_SUBAGENT" != "1" ]; then
  OFFLINE_ENABLED="0"
  if [ -r "$OFFLINE_FLAG_PATH" ]; then
    RAW_FLAG=""
    # 兼容无尾随换行符的标志文件（如手工 printf '1'）
    if IFS= read -r RAW_FLAG < "$OFFLINE_FLAG_PATH" 2>/dev/null || [ -n "$RAW_FLAG" ]; then
      case "$RAW_FLAG" in
        1|1[[:space:]]*) OFFLINE_ENABLED="1" ;;
      esac
    fi
  fi

  if [ "$OFFLINE_ENABLED" = "1" ] && [ -x "$AFPLAY_BIN" ] && [ -r "$FALLBACK_SOUND" ]; then
    SHOULD_RING="1"
    if [ -n "$PAYLOAD" ] && [ -x "$PLUTIL_BIN" ]; then
      # 先校验顶层 JSON 合法性，非法 JSON 或工具异常一律 fail-open 放行不误吞
      # WHY-NOT: 不用 plutil -lint：它在新版 macOS 上只认 plist，对合法 JSON 也报错，会让下面的过滤整段失效
      if /usr/bin/printf '%s' "$PAYLOAD" | "$PLUTIL_BIN" -convert json -o /dev/null - >/dev/null 2>&1; then
        JSON_SUB="$(extract_json_field "$PAYLOAD" "isSubagent")"
        [ -z "$JSON_SUB" ] && JSON_SUB="$(extract_json_field "$PAYLOAD" "is_subagent")"
        if [ "$JSON_SUB" = "true" ] || [ "$JSON_SUB" = "1" ]; then
          SHOULD_RING="0"
        fi

        if [ "$SHOULD_RING" = "1" ]; then
          RAW_EVT="$(extract_json_field "$PAYLOAD" "hookEventName")"
          [ -z "$RAW_EVT" ] && RAW_EVT="$(extract_json_field "$PAYLOAD" "hook_event_name")"
          [ -z "$RAW_EVT" ] && RAW_EVT="$(extract_json_field "$PAYLOAD" "event")"
          case "$RAW_EVT" in
            SubagentStop|subagentstop|subagent_stop|subagent-stop) SHOULD_RING="0" ;;
          esac
        fi

        if [ "$SHOULD_RING" = "1" ]; then
          ERR_TEXT="$(extract_json_field "$PAYLOAD" "error")"
          [ -z "$ERR_TEXT" ] && ERR_TEXT="$(extract_json_field "$PAYLOAD" "errorMessage")"
          [ -z "$ERR_TEXT" ] && ERR_TEXT="$(extract_json_field "$PAYLOAD" "error_message")"

          REASON="$(extract_json_field "$PAYLOAD" "terminationReason")"
          [ -z "$REASON" ] && REASON="$(extract_json_field "$PAYLOAD" "termination_reason")"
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
            FULLY_IDLE="$(extract_json_field "$PAYLOAD" "fullyIdle")"
            [ -z "$FULLY_IDLE" ] && FULLY_IDLE="$(extract_json_field "$PAYLOAD" "fully_idle")"
            if [ "$FULLY_IDLE" = "false" ] || [ "$FULLY_IDLE" = "0" ]; then
              SHOULD_RING="0"
            fi
            # Claude Code 停下但后台子智能体还在跑，同样不算完成
            BG_TASKS="$(/usr/bin/printf '%s' "$PAYLOAD" | "$PLUTIL_BIN" -extract background_tasks json -o - - 2>/dev/null || true)"
            case "$BG_TASKS" in
              *'"type":"subagent"'*|*'"type":"workflow"'*|*'"type":"teammate"'*) SHOULD_RING="0" ;;
            esac
          fi
        fi

        # 仅在仍拟响铃时才读常规 transcript 首行（上限 64KB，覆实测最大 13.5KB 长 Prompt 子智能体）
        if [ "$SHOULD_RING" = "1" ]; then
          TPATH="$(extract_json_field "$PAYLOAD" "transcriptPath")"
          [ -z "$TPATH" ] && TPATH="$(extract_json_field "$PAYLOAD" "transcript_path")"
          if [ -n "$TPATH" ] && [ -f "$TPATH" ] && [ -r "$TPATH" ]; then
            FIRST_LINE="$(/usr/bin/head -c 65536 "$TPATH" 2>/dev/null | /usr/bin/head -n 1 2>/dev/null || true)"
            if [ -n "$FIRST_LINE" ]; then
              STEP_IDX="$(extract_json_field "$FIRST_LINE" "step_index")"
              STEP_TYPE="$(extract_json_field "$FIRST_LINE" "type")"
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
fi

/usr/bin/printf '{}\n'
exit 0

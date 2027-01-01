#!/usr/bin/env bash
set -euo pipefail
trap 'echo "[test_hooks] 意外中断：行号=$LINENO 退出码=$? 命令=$BASH_COMMAND" >&2' ERR

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLUGIN_DIR="$ROOT_DIR/plugin"
DISPATCH="$PLUGIN_DIR/hooks/dispatch.sh"

echo "[test_hooks] 1/3 校验 plugin.json 与 hooks.json 结构契约..."
python3 - "$PLUGIN_DIR" <<'PY'
import json, pathlib, sys

plugin_dir = pathlib.Path(sys.argv[1])
manifest = json.loads((plugin_dir / "plugin.json").read_text(encoding="utf-8"))
allowed_keys = {"name", "displayName", "version", "description", "logo", "suggestedPrompts", "author", "homepage", "repository", "disabled"}
unknown = set(manifest.keys()) - allowed_keys
assert not unknown, f"plugin.json 包含未支持顶层字段: {unknown}"
assert manifest.get("name") == "gemini-neko-pet", "plugin.json name 不匹配"

hooks = json.loads((plugin_dir / "hooks.json").read_text(encoding="utf-8"))
assert "gemini-neko-pet" in hooks, "hooks.json 缺少顶层 gemini-neko-pet hook 组"
group = hooks["gemini-neko-pet"]

for flat_event in ("PreInvocation", "Stop"):
    entries = group.get(flat_event)
    assert isinstance(entries, list) and len(entries) >= 1, f"{flat_event} 必须为非空数组"
    assert "command" in entries[0], f"{flat_event} 必须为平铺 handler 结构"

for grouped_event in ("PreToolUse", "PostToolUse"):
    entries = group.get(grouped_event)
    assert isinstance(entries, list) and len(entries) >= 1, f"{grouped_event} 必须为非空数组"
    assert "matcher" in entries[0] and isinstance(entries[0].get("hooks"), list), f"{grouped_event} 必须为 matcher + hooks 分组结构"

print("[test_hooks] plugin.json & hooks.json 结构契约通过")
PY

echo "[test_hooks] 2/3 测试在线 Socket 推送、Header 透传、HTTP 400 不误判离线与严格 {} 契约..."
TMP_DIR="$(mktemp -d /tmp/neko-hook-test.XXXXXX)"
trap 'chmod -R u+w "$TMP_DIR" 2>/dev/null || true; rm -rf "$TMP_DIR"' EXIT

SOCK_PATH="$TMP_DIR/neko.sock"
RECV_LOG="$TMP_DIR/received.jsonl"
MOCK_AFPLAY="$TMP_DIR/mock_afplay.sh"
AFPLAY_LOG="$TMP_DIR/afplay.log"
OFFLINE_FLAG="$TMP_DIR/offline_fallback_enabled"

cat > "$MOCK_AFPLAY" <<EOF
#!/bin/sh
echo "\$*" >> "$AFPLAY_LOG"
# 故意 sleep 2.0s，验证 dispatch.sh 后台启动且 stdio 已重定向、绝不阻塞父进程返回
/bin/sleep 2.0
EOF
chmod +x "$MOCK_AFPLAY"

# 启动极简 Unix Socket HTTP mock server 接收 6 条请求（第 6 条模拟在线返回 400 Bad Request）后自动退出
python3 - "$SOCK_PATH" "$RECV_LOG" <<'PY' &
import os, socket, sys

sock_path, log_path = sys.argv[1], sys.argv[2]
if os.path.exists(sock_path):
    os.unlink(sock_path)

srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
os.chmod(sock_path, 0o600)
srv.listen(16)
srv.settimeout(5.0)

received = []
try:
    for idx in range(6):
        conn, _ = srv.accept()
        with conn:
            data = b""
            while b"\r\n\r\n" not in data:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                data += chunk
            head, _, body = data.partition(b"\r\n\r\n")
            head_text = head.decode("utf-8", "ignore")
            cl = 0
            src_app = ""
            is_sub = ""
            for line in head_text.split("\r\n"):
                low = line.lower()
                if low.startswith("content-length:"):
                    cl = int(line.split(":", 1)[1].strip())
                elif low.startswith("x-neko-source-app:"):
                    src_app = line.split(":", 1)[1].strip()
                elif low.startswith("x-neko-is-subagent:"):
                    is_sub = line.split(":", 1)[1].strip()
            while len(body) < cl:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                body += chunk
            received.append(f"{src_app}\t{is_sub}\t{body[:cl].decode('utf-8', 'ignore')}")
            if idx == 5:
                resp = b'HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 27\r\nConnection: close\r\n\r\n{"ok":false,"error":"size"}'
            else:
                resp = b'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{"ok":true}'
            conn.sendall(resp)
finally:
    srv.close()
    if os.path.exists(sock_path):
        os.unlink(sock_path)

with open(log_path, "w", encoding="utf-8") as f:
    for item in received:
        f.write(item + "\n")
PY
MOCK_PID=$!

for _ in $(seq 1 30); do
  [[ -S "$SOCK_PATH" ]] && break
  sleep 0.05
done
[[ -S "$SOCK_PATH" ]] || { echo "[test_hooks] mock socket 未能启动" >&2; exit 1; }

# 显式剥离父进程跨工具与静默环境变量，防止在 Antigravity / Claude Code 内跑门禁时污染结果或短路离线测试
run_hook_expect_empty_json() {
  local event="$1"
  local payload="$2"
  local out
  out="$(printf '%s' "$payload" | env \
    -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT \
    -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
    NEKO_SOCK_PATH="$SOCK_PATH" \
    NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" \
    NEKO_AFPLAY_BIN="$MOCK_AFPLAY" \
    NEKO_SOURCE_APP="com.google.antigravity" \
    "$DISPATCH" "$event")"
  if [[ "$out" != "{}" ]]; then
    echo "[test_hooks] 失败：$event stdout 必须严格为 {}，实际为: [$out]" >&2
    exit 1
  fi
}

run_hook_expect_empty_json "PreInvocation" '{"hookEventName":"PreInvocation","conversationId":"h-1","cwd":"/Users/me/Projects/gemini-neko-pet"}'
run_hook_expect_empty_json "PreToolUse" '{"hookEventName":"PreToolUse","conversationId":"h-1","toolCall":{"id":"t1","name":"run_command"}}'
run_hook_expect_empty_json "PostToolUse" '{"hookEventName":"PostToolUse","conversationId":"h-1","toolCall":{"id":"t1","name":"run_command"}}'
run_hook_expect_empty_json "Stop" '{"hookEventName":"Stop","conversationId":"h-1","terminationReason":"NO_TOOL_CALL","fullyIdle":true}'
# 第 5 条验证子智能体环境变量触发 X-Neko-Is-Subagent: 1 透传
SUB_OUT="$(printf '%s' '{"hookEventName":"Stop","conversationId":"sub-1","terminationReason":"NO_TOOL_CALL","fullyIdle":true}' | \
  env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  ANTIGRAVITY_CONVERSATION_ID="sub-1" ANTIGRAVITY_ROOT_CONVERSATION_ID="root-1" \
  NEKO_SOCK_PATH="$SOCK_PATH" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$MOCK_AFPLAY" NEKO_SOURCE_APP="com.google.antigravity" \
  "$DISPATCH" "Stop")"
[[ "$SUB_OUT" == "{}" ]] || { echo "[test_hooks] 失败：子智能体在线推送 stdout 必须为 {}" >&2; exit 1; }
# 第 6 条：即使 offline_fallback_enabled=1，在线桌宠返回 400（如超限包）也绝不得误判离线触发 afplay
printf '1\n' > "$OFFLINE_FLAG"
run_hook_expect_empty_json "Stop" '{"hookEventName":"Stop","conversationId":"h-400","terminationReason":"NO_TOOL_CALL","fullyIdle":true}'
rm -f "$OFFLINE_FLAG"

wait "$MOCK_PID"

LINE_COUNT="$(wc -l < "$RECV_LOG" | tr -d ' ')"
if [[ "$LINE_COUNT" != "6" ]]; then
  echo "[test_hooks] 失败：mock server 应收到 6 条事件，实际收到 $LINE_COUNT 条" >&2
  exit 1
fi
if ! grep -q "^com.google.antigravity	" "$RECV_LOG"; then
  echo "[test_hooks] 失败：dispatch.sh 未正确透传 X-Neko-Source-App Header" >&2
  exit 1
fi
if ! grep -q "^com.google.antigravity	0	" "$RECV_LOG"; then
  echo "[test_hooks] 失败：普通主会话的 X-Neko-Is-Subagent 应为 0" >&2
  exit 1
fi
if ! grep -q "^com.google.antigravity	1	" "$RECV_LOG"; then
  echo "[test_hooks] 失败：子智能体会话未正确透传 X-Neko-Is-Subagent=1 Header" >&2
  exit 1
fi
if [[ -f "$AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：在线状态（含返回 HTTP 400）不应触发离线 afplay 兜底" >&2
  exit 1
fi

echo "[test_hooks] 3/3 测试离线兜底默认静默 + 原生 plutil 过滤 + 边界放行与无尾换行兼容..."
# 3a) 默认关闭（标志文件不存在或为 0）时，离线 Stop 必须彻底静默不触发 afplay
run_hook_expect_empty_json "Stop" '{"hookEventName":"Stop","conversationId":"offline-muted","terminationReason":"NO_TOOL_CALL","fullyIdle":true}'
printf '0\n' > "$OFFLINE_FLAG"
run_hook_expect_empty_json "Stop" '{"hookEventName":"Stop","conversationId":"offline-zero","terminationReason":"NO_TOOL_CALL","fullyIdle":true}'
if [[ -f "$AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：offline_fallback_enabled 缺失或为 0 时绝不应触发离线 afplay" >&2
  exit 1
fi

# 3b) 显式开启（故意测试无尾随换行符 printf '1'），验证 7 类边界过滤全部静默：
printf '1' > "$OFFLINE_FLAG"
SUB_TRANSCRIPT="$TMP_DIR/sub_transcript_long.jsonl"
# 构造 >12KB 长首行（复现真实长 Prompt 子智能体 >8KB 场景）
python3 - "$SUB_TRANSCRIPT" <<'PY'
import json, sys
line = json.dumps({"step_index": 0, "source": "SYSTEM_SDK", "type": "SYSTEM_MESSAGE", "content": "甲" * 4500}, ensure_ascii=False)
with open(sys.argv[1], "w", encoding="utf-8") as f:
    f.write(line + "\n{\"step_index\":1}\n")
PY

assert_offline_silent_case() {
  local label="$1"
  local ev="$2"
  local payload="$3"
  run_hook_expect_empty_json "$ev" "$payload"
  sleep 0.15
  if [[ -f "$AFPLAY_LOG" ]]; then
    echo "[test_hooks] 失败：离线过滤边界用例 [${label}] 误触发了 afplay！记录：$(cat "$AFPLAY_LOG")" >&2
    local diag_file="$TMP_DIR/diag_payload.json"
    printf '%s' "$payload" > "$diag_file"
    echo "[test_hooks] plutil 诊断（-convert json -o -）：" >&2
    /usr/bin/plutil -convert json -o - "$diag_file" 2>&1 | head -c 300 >&2 || true
    echo "" >&2
    echo "[test_hooks] plutil 诊断（extract error / fullyIdle）：" >&2
    /usr/bin/plutil -extract error raw -o - "$diag_file" 2>&1 | head -c 200 >&2; echo " (rc=$?)" >&2
    /usr/bin/plutil -extract fullyIdle raw -o - "$diag_file" 2>&1 | head -c 200 >&2; echo " (rc=$?)" >&2
    exit 1
  fi
}

assert_offline_silent_case "PreToolUse非Stop" "PreToolUse" '{"hookEventName":"PreToolUse","conversationId":"offline-1","toolCall":{"id":"t2","name":"edit_file"}}'
assert_offline_silent_case "fullyIdle:false" "Stop" '{"hookEventName":"Stop","conversationId":"offline-bg","terminationReason":"NO_TOOL_CALL","fullyIdle":false}'
assert_offline_silent_case "USER_CANCELED" "Stop" '{"hookEventName":"Stop","conversationId":"offline-cancel","terminationReason":"USER_CANCELED","fullyIdle":true}'
assert_offline_silent_case "TERMINAL_CUSTOM_HOOK_compact" "Stop" '{"hookEventName":"Stop","conversationId":"offline-compact","terminationReason":"TERMINAL_CUSTOM_HOOK","fullyIdle":true}'
assert_offline_silent_case "长首行SYSTEM_MESSAGE子智能体" "Stop" "{\"hookEventName\":\"Stop\",\"conversationId\":\"offline-sub-t\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":true,\"transcriptPath\":\"$SUB_TRANSCRIPT\"}"
OUT_ENV_SUB="$(printf '%s' '{"hookEventName":"Stop","conversationId":"sub-x","terminationReason":"NO_TOOL_CALL","fullyIdle":true}' | \
  env -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  ANTIGRAVITY_CONVERSATION_ID="sub-x" ANTIGRAVITY_ROOT_CONVERSATION_ID="root-x" \
  NEKO_SOCK_PATH="$SOCK_PATH" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$MOCK_AFPLAY" \
  "$DISPATCH" "Stop")"
[[ "$OUT_ENV_SUB" == "{}" ]] || { echo "[test_hooks] 失败：离线子智能体 Stop stdout 必须为 {}" >&2; exit 1; }
sleep 0.15
if [[ -f "$AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：离线过滤边界用例 [ENV子智能体] 误触发了 afplay！记录：$(cat "$AFPLAY_LOG")" >&2
  exit 1
fi

assert_offline_silent_case "Claude后台subagent" "Stop" '{"hook_event_name":"Stop","session_id":"offline-cc-sub","background_tasks":[{"id":"1","type":"subagent","status":"running"}]}'
# 播音是后台启动的，最后再统一宽限等待 0.6s 防止异步漏网
sleep 0.6
if [[ -f "$AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：离线过滤边界最终兜底检查捕获到异步误响：$(cat "$AFPLAY_LOG")" >&2
  exit 1
fi

# 3b-2) 模拟 macOS 14/15 plutil 缺键时向 stdout 打印报错并 exit 1 的回归保护：fullyIdle:false 绝不得误判 ERR_TEXT 非空而响铃
MACOS15_PLUTIL="$TMP_DIR/mock_macos15_plutil.sh"
cat > "$MACOS15_PLUTIL" <<'SH'
#!/bin/sh
out="$(/usr/bin/plutil "$@" 2>&1)"
rc=$?
# 模拟 macOS 14/15：失败时把错误信息输出到 stdout 而非 stderr
printf '%s\n' "$out"
exit $rc
SH
chmod +x "$MACOS15_PLUTIL"
OUT_M15="$(printf '%s' '{"hookEventName":"Stop","conversationId":"offline-m15","terminationReason":"NO_TOOL_CALL","fullyIdle":false}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  NEKO_SOCK_PATH="$SOCK_PATH" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$MOCK_AFPLAY" NEKO_PLUTIL_BIN="$MACOS15_PLUTIL" \
  "$DISPATCH" "Stop")"
[[ "$OUT_M15" == "{}" ]] || { echo "[test_hooks] 失败：macOS 15 plutil 模拟用例 stdout 必须为 {}" >&2; exit 1; }
sleep 0.3
if [[ -f "$AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：macOS 15 plutil 缺键写 stdout 报错回归触发了误响：$(cat "$AFPLAY_LOG")" >&2
  exit 1
fi

wait_for_afplay_lines() {
  local expected="$1"
  for _ in $(seq 1 50); do
    if [[ -f "$AFPLAY_LOG" ]]; then
      local n
      n="$(wc -l < "$AFPLAY_LOG" | tr -d ' ')"
      if [[ "$n" -ge "$expected" ]]; then
        return 0
      fi
    fi
    sleep 0.05
  done
  echo "[test_hooks] 失败：等待后台 afplay 记录达到 $expected 条超时" >&2
  exit 1
}

# 3c) 显式开启（仍用无尾换行 printf '1'）且为正常主对话终态 Stop（正文故意含干扰词）-> 非阻塞 <0.8s 且触发 afplay
python3 - "$DISPATCH" "$SOCK_PATH" "$OFFLINE_FLAG" "$MOCK_AFPLAY" <<'PY'
import json, os, subprocess, sys, time

dispatch, sock_path, offline_flag, mock_afplay = sys.argv[1:5]
env = os.environ.copy()
env["NEKO_SOCK_PATH"] = sock_path
env["NEKO_OFFLINE_FALLBACK_FLAG_PATH"] = offline_flag
env["NEKO_AFPLAY_BIN"] = mock_afplay
env.pop("ANTIGRAVITY_CONVERSATION_ID", None)
env.pop("ANTIGRAVITY_ROOT_CONVERSATION_ID", None)
env.pop("ANTIGRAVITY_AGENT", None)
env.pop("CLAUDECODE", None)
env.pop("CLAUDE_CODE_ENTRYPOINT", None)
env.pop("NEKO_SILENT", None)

payload = json.dumps({
    "hookEventName": "Stop",
    "conversationId": "offline-real-ok",
    "terminationReason": "NO_TOOL_CALL",
    "fullyIdle": True,
    "lastUserInput": '请帮我查一下 "fullyIdle":false 和 USER_CANCELED 怎么处理',
})

start = time.monotonic()
proc = subprocess.run(
    [dispatch, "Stop"],
    input=payload,
    text=True,
    capture_output=True,
    env=env,
    timeout=3.0,
)
elapsed = time.monotonic() - start
assert proc.returncode == 0, f"非零退出码: {proc.returncode}"
assert proc.stdout.strip() == "{}", f"stdout 必须严格为 {{}}，实际: {proc.stdout!r}"
assert elapsed < 1.2, f"Stop 离线兜底耗时过长 ({elapsed:.3f}s)，疑似后台 afplay 管道未重定向导致阻塞！"
print(f"[test_hooks] 显式开启离线 Stop（原生 plutil + 无尾换行标志）非阻塞返回成功 ({elapsed*1000:.1f}ms)")
PY
wait_for_afplay_lines 1

# 3d) TERMINAL_CUSTOM_HOOK 携带显式 error 时仍应触发离线报错响铃
run_hook_expect_empty_json "Stop" '{"hookEventName":"Stop","conversationId":"offline-hook-err","terminationReason":"TERMINAL_CUSTOM_HOOK","error":"blocked by policy","fullyIdle":true}'
wait_for_afplay_lines 2

# 3e) 解析器异常（模拟立即 exit 1 的假工具）时必须 fail-open 放行响铃，绝不静默吞掉
FAIL_PLUTIL="$TMP_DIR/fail_plutil.sh"
printf '#!/bin/sh\nexit 1\n' > "$FAIL_PLUTIL"
chmod +x "$FAIL_PLUTIL"
OUT_FAIL_TOOL="$(printf '%s' '{"hookEventName":"Stop","conversationId":"offline-failopen","terminationReason":"NO_TOOL_CALL"}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  NEKO_SOCK_PATH="$SOCK_PATH" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$MOCK_AFPLAY" NEKO_PLUTIL_BIN="$FAIL_PLUTIL" \
  "$DISPATCH" "Stop")"
[[ "$OUT_FAIL_TOOL" == "{}" ]] || { echo "[test_hooks] 失败：解析器异常时 stdout 必须为 {}" >&2; exit 1; }
wait_for_afplay_lines 3

echo "[test_hooks] 3f) 验证只读临时目录兜底（TMPDIR 不可写回退 /tmp；两处均不可写时在线管道直传且拒收排空防 SIGPIPE）..."
RO_TMP_DIR="$TMP_DIR/ro_tmp"
mkdir -p "$RO_TMP_DIR"
chmod 555 "$RO_TMP_DIR"
RO_SOCK_PATH="$TMP_DIR/ro.sock"
RO_RECV_LOG="$TMP_DIR/ro_received.jsonl"
RO_AFPLAY_LOG="$TMP_DIR/ro_afplay.log"
RO_MOCK_AFPLAY="$TMP_DIR/ro_mock_afplay.sh"
cat > "$RO_MOCK_AFPLAY" <<EOF
#!/bin/sh
echo "\$*" >> "$RO_AFPLAY_LOG"
EOF
chmod +x "$RO_MOCK_AFPLAY"

# 接收 3 条请求：第 1 条 TMPDIR 只读回退 /tmp，第 2 条两处只读管道直传，第 3 条读头后立即返回 400 拒收 256KB 大载荷
python3 - "$RO_SOCK_PATH" "$RO_RECV_LOG" <<'PY' &
import os, socket, sys

sock_path, log_path = sys.argv[1], sys.argv[2]
if os.path.exists(sock_path):
    os.unlink(sock_path)

srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sock_path)
os.chmod(sock_path, 0o600)
srv.listen(8)
srv.settimeout(5.0)

received = []
try:
    for idx in range(3):
        conn, _ = srv.accept()
        with conn:
            data = b""
            while b"\r\n\r\n" not in data:
                chunk = conn.recv(4096)
                if not chunk:
                    break
                data += chunk
            head, _, body = data.partition(b"\r\n\r\n")
            if idx == 2:
                # 故意不等读完 256KB 就回 400 关闭，验证上游写端无 BrokenPipeError / SIGPIPE
                received.append("rejected-400")
                conn.sendall(b'HTTP/1.1 400 Bad Request\r\nContent-Type: application/json\r\nContent-Length: 27\r\nConnection: close\r\n\r\n{"ok":false,"error":"size"}')
                continue
            head_text = head.decode("utf-8", "ignore")
            cl = 0
            for line in head_text.split("\r\n"):
                if line.lower().startswith("content-length:"):
                    cl = int(line.split(":", 1)[1].strip())
            if cl > 0:
                while len(body) < cl:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    body += chunk
                payload = body[:cl]
            else:
                # chunked 传输解码（curl --data-binary @- 读未知长度管道时走 Transfer-Encoding: chunked）
                while b"0\r\n\r\n" not in body:
                    chunk = conn.recv(4096)
                    if not chunk:
                        break
                    body += chunk
                raw = body
                out = bytearray()
                pos = 0
                while True:
                    rn = raw.find(b"\r\n", pos)
                    if rn < 0:
                        break
                    size = int(raw[pos:rn].split(b";", 1)[0], 16)
                    pos = rn + 2
                    if size == 0:
                        break
                    out.extend(raw[pos:pos + size])
                    pos += size + 2
                payload = bytes(out)
            received.append(payload.decode("utf-8", "ignore"))
            conn.sendall(b'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{"ok":true}')
finally:
    srv.close()
    if os.path.exists(sock_path):
        os.unlink(sock_path)

with open(log_path, "w", encoding="utf-8") as f:
    for item in received:
        f.write(item + "\n")
PY
RO_MOCK_PID=$!

for _ in $(seq 1 30); do
  [[ -S "$RO_SOCK_PATH" ]] && break
  sleep 0.05
done
[[ -S "$RO_SOCK_PATH" ]] || { echo "[test_hooks] ro mock socket 未能启动" >&2; exit 1; }

python3 - "$DISPATCH" "$RO_SOCK_PATH" "$RO_TMP_DIR" "$OFFLINE_FLAG" "$RO_MOCK_AFPLAY" <<'PY'
import json, os, subprocess, sys

dispatch, sock_path, ro_dir, offline_flag, mock_afplay = sys.argv[1:6]
base_env = os.environ.copy()
base_env.pop("ANTIGRAVITY_CONVERSATION_ID", None)
base_env.pop("ANTIGRAVITY_ROOT_CONVERSATION_ID", None)
base_env.pop("ANTIGRAVITY_AGENT", None)
base_env.pop("CLAUDECODE", None)
base_env.pop("CLAUDE_CODE_ENTRYPOINT", None)
base_env.pop("NEKO_SILENT", None)
base_env["NEKO_SOCK_PATH"] = sock_path
base_env["NEKO_OFFLINE_FALLBACK_FLAG_PATH"] = offline_flag
base_env["NEKO_AFPLAY_BIN"] = mock_afplay

# 1) 仅 TMPDIR 只读：回退 /tmp，原样送达 Trae 载荷
env1 = dict(base_env, TMPDIR=ro_dir)
p1 = json.dumps({"hook_event_name": "Stop", "session_id": "trae-ro-1", "workspace_roots": ["/Users/dev/proj-a"]})
r1 = subprocess.run([dispatch, "Stop"], input=p1, text=True, capture_output=True, env=env1, timeout=3.0)
assert r1.returncode == 0 and r1.stdout.strip() == "{}", f"场景1失败: {r1.returncode} {r1.stdout!r}"

# 2) TMPDIR 与回退目录均只读：在线管道直传原载荷，绝不变成 {"hookEventName":"Stop"}
env2 = dict(base_env, TMPDIR=ro_dir, NEKO_FALLBACK_TMPDIR=ro_dir)
p2 = json.dumps({"hook_event_name": "Stop", "session_id": "trae-ro-2", "workspace_roots": ["/Users/dev/proj-b"]})
r2 = subprocess.run([dispatch, "Stop"], input=p2, text=True, capture_output=True, env=env2, timeout=3.0)
assert r2.returncode == 0 and r2.stdout.strip() == "{}", f"场景2失败: {r2.returncode} {r2.stdout!r}"

# 3) 两处均只读 + 256KB 大载荷被在线服务端提前 400 拒收：上游写完无 BrokenPipeError，且不误判离线
big_payload = json.dumps({"hook_event_name": "Stop", "session_id": "trae-ro-big", "blob": "x" * 262144})
r3 = subprocess.run([dispatch, "Stop"], input=big_payload, text=True, capture_output=True, env=env2, timeout=3.0)
assert r3.returncode == 0 and r3.stdout.strip() == "{}", f"场景3失败: {r3.returncode} {r3.stdout!r}"
PY
wait "$RO_MOCK_PID"

python3 - "$RO_RECV_LOG" <<'PY'
import json, sys
lines = [l.rstrip("\n") for l in open(sys.argv[1], encoding="utf-8")]
assert len(lines) == 3, f"应收到 3 条只读兜底请求，实际 {len(lines)}"
obj1 = json.loads(lines[0])
obj2 = json.loads(lines[1])
assert obj1.get("hook_event_name") == "Stop" and obj1.get("session_id") == "trae-ro-1" and "hookEventName" not in obj1, obj1
assert obj2.get("hook_event_name") == "Stop" and obj2.get("session_id") == "trae-ro-2" and "hookEventName" not in obj2, obj2
assert lines[2] == "rejected-400"
print("[test_hooks] 只读临时目录回退与在线管道直传校验通过")
PY
if [[ -f "$RO_AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：只读临时目录在线返回 400 不应误触发离线 afplay" >&2
  exit 1
fi

# 4) 两处均只读 + 离线 Stop + 开启离线兜底：不崩溃且允许离线响铃兜底
OUT_RO_OFFLINE="$(printf '%s' '{"hook_event_name":"Stop","session_id":"trae-ro-off"}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  TMPDIR="$RO_TMP_DIR" NEKO_FALLBACK_TMPDIR="$RO_TMP_DIR" \
  NEKO_SOCK_PATH="$RO_SOCK_PATH" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$RO_MOCK_AFPLAY" \
  "$DISPATCH" "Stop")"
[[ "$OUT_RO_OFFLINE" == "{}" ]] || { echo "[test_hooks] 失败：只读目录离线 Stop stdout 必须为 {}" >&2; exit 1; }
for _ in $(seq 1 40); do
  [[ -s "$RO_AFPLAY_LOG" ]] && break
  sleep 0.05
done
[[ -s "$RO_AFPLAY_LOG" ]] || { echo "[test_hooks] 失败：只读目录离线 Stop 兜底未触发 afplay" >&2; exit 1; }

# 5) 在线默认路径（未开离线兜底）：即使 TMPDIR 与 /tmp 均只读，也完全不创建临时文件，直接管道直传且携带 X-Neko-Event 头
ZERO_SOCK="$TMP_DIR/zero.sock"
ZERO_LOG="$TMP_DIR/zero.log"
python3 - "$ZERO_SOCK" "$ZERO_LOG" <<'PY' &
import os, socket, sys
sp, lp = sys.argv[1], sys.argv[2]
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sp); os.chmod(sp, 0o600); srv.listen(4); srv.settimeout(5.0)
try:
    conn, _ = srv.accept()
    with conn:
        data = b""
        while b"\r\n\r\n" not in data:
            ch = conn.recv(4096)
            if not ch: break
            data += ch
        head, _, body = data.partition(b"\r\n\r\n")
        cl = 0; ev = ""
        for line in head.decode("utf-8", "ignore").split("\r\n"):
            if line.lower().startswith("content-length:"): cl = int(line.split(":", 1)[1].strip())
            if line.lower().startswith("x-neko-event:"): ev = line.split(":", 1)[1].strip()
        while len(body) < cl:
            ch = conn.recv(4096)
            if not ch: break
            body += ch
        with open(lp, "w", encoding="utf-8") as f:
            f.write(ev + "\t" + body[:cl].decode("utf-8", "ignore"))
        conn.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{"ok":true}')
finally:
    srv.close(); os.path.exists(sp) and os.unlink(sp)
PY
ZERO_PID=$!
for _ in $(seq 1 30); do [[ -S "$ZERO_SOCK" ]] && break; sleep 0.05; done
OUT_ZERO="$(printf '%s' '{"hook_event_name":"Stop","session_id":"zero-disk-1","last_assistant_message":"secret-no-disk"}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  TMPDIR="$RO_TMP_DIR" NEKO_FALLBACK_TMPDIR="$RO_TMP_DIR" \
  NEKO_SOCK_PATH="$ZERO_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$TMP_DIR/nonexistent_flag" \
  "$DISPATCH" "Stop")"
[[ "$OUT_ZERO" == "{}" ]] || { echo "[test_hooks] 失败：在线零落盘路径 stdout 必须为 {}" >&2; exit 1; }
wait "$ZERO_PID"
grep -q '^Stop	.*"zero-disk-1"' "$ZERO_LOG" || { echo "[test_hooks] 失败：在线零落盘路径未正确透传 X-Neko-Event 与正文: $(cat "$ZERO_LOG")" >&2; exit 1; }
chmod u+w "$RO_TMP_DIR"

echo "[test_hooks] 3g) 测试 NEKO_SILENT 协议、新 Header 透传与离线跨工具嵌套过滤..."
SILENT_SOCK="$TMP_DIR/silent.sock"
SILENT_LOG="$TMP_DIR/silent_hdrs.jsonl"
SILENT_AFPLAY_LOG="$TMP_DIR/silent_afplay.log"
SILENT_MOCK_AFPLAY="$TMP_DIR/silent_mock_afplay.sh"
cat > "$SILENT_MOCK_AFPLAY" <<EOF
#!/bin/sh
echo "\$*" >> "$SILENT_AFPLAY_LOG"
EOF
chmod +x "$SILENT_MOCK_AFPLAY"

python3 - "$SILENT_SOCK" "$SILENT_LOG" <<'PY' &
import json, os, socket, sys
sp, lp = sys.argv[1], sys.argv[2]
srv = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
srv.bind(sp); os.chmod(sp, 0o600); srv.listen(8); srv.settimeout(5.0)
rows = []
try:
    for _ in range(2):
        conn, _ = srv.accept()
        with conn:
            data = b""
            while b"\r\n\r\n" not in data:
                ch = conn.recv(4096)
                if not ch: break
                data += ch
            head, _, body = data.partition(b"\r\n\r\n")
            hdrs = {}
            for line in head.decode("utf-8", "ignore").split("\r\n")[1:]:
                if ":" in line:
                    k, v = line.split(":", 1)
                    hdrs[k.strip().lower()] = v.strip()
            cl = int(hdrs.get("content-length", "0"))
            while len(body) < cl:
                ch = conn.recv(4096)
                if not ch: break
                body += ch
            rows.append({
                "subagent": hdrs.get("x-neko-is-subagent", ""),
                "force": hdrs.get("x-neko-force-notify", ""),
                "pid": hdrs.get("x-neko-hook-pid", ""),
                "markers": hdrs.get("x-neko-env-markers", ""),
            })
            conn.sendall(b'HTTP/1.1 200 OK\r\nContent-Length: 11\r\nConnection: close\r\n\r\n{"ok":true}')
finally:
    srv.close(); os.path.exists(sp) and os.unlink(sp)
with open(lp, "w", encoding="utf-8") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
PY
SILENT_PID=$!
for _ in $(seq 1 30); do [[ -S "$SILENT_SOCK" ]] && break; sleep 0.05; done

# NEKO_SILENT=1 在线直接秒退，绝不发给 socket
OUT_S1="$(printf '%s' '{"hookEventName":"Stop","conversationId":"silent-1","fullyIdle":true}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT \
  NEKO_SILENT=1 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$SILENT_MOCK_AFPLAY" \
  "$DISPATCH" "Stop")"
[[ "$OUT_S1" == "{}" ]] || { echo "[test_hooks] 失败：NEKO_SILENT=1 stdout 必须为 {}" >&2; exit 1; }

# 跨工具环境变量上报 X-Neko-Env-Markers，同时 X-Neko-Is-Subagent 严格保持 0
OUT_S2="$(printf '%s' '{"hookEventName":"Stop","conversationId":"nested-hdr-1","fullyIdle":true}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u NEKO_SILENT \
  CLAUDECODE=1 ANTIGRAVITY_AGENT=1 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$TMP_DIR/nonexistent_flag" \
  "$DISPATCH" "Stop")"
[[ "$OUT_S2" == "{}" ]] || { echo "[test_hooks] 失败：跨工具标记测试 stdout 必须为 {}" >&2; exit 1; }

# NEKO_SILENT=0 透传 X-Neko-Force-Notify: 1 与数字 X-Neko-Hook-PID
OUT_S3="$(printf '%s' '{"hookEventName":"Stop","conversationId":"force-hdr-1","fullyIdle":true}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT \
  NEKO_SILENT=0 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$TMP_DIR/nonexistent_flag" \
  "$DISPATCH" "Stop")"
[[ "$OUT_S3" == "{}" ]] || { echo "[test_hooks] 失败：NEKO_SILENT=0 stdout 必须为 {}" >&2; exit 1; }
wait "$SILENT_PID"

python3 - "$SILENT_LOG" <<'PY'
import json, sys
rows = [json.loads(l) for l in open(sys.argv[1], encoding="utf-8")]
assert len(rows) == 2, f"NEKO_SILENT=1 应被拦截，mock server 仅应收到 2 条，实际 {len(rows)}"
assert rows[0]["subagent"] == "0" and rows[0]["force"] == "0" and rows[0]["markers"] == "claude,agy_agent" and rows[0]["pid"].isdigit(), rows[0]
assert rows[1]["subagent"] == "0" and rows[1]["force"] == "1" and rows[1]["markers"] == "" and rows[1]["pid"].isdigit(), rows[1]
print("[test_hooks] NEKO_SILENT 与跨工具 Header 透传校验通过")
PY

# 离线兜底开启时：NEKO_SILENT=1、Antigravity+CLAUDECODE=1、Claude+ANTIGRAVITY_AGENT=1 均必须静默；加 NEKO_SILENT=0 逃生阀则放行响铃
printf '%s' '{"hookEventName":"Stop","conversationId":"off-s1","fullyIdle":true}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT \
  NEKO_SILENT=1 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$SILENT_MOCK_AFPLAY" \
  "$DISPATCH" "Stop" >/dev/null
printf '%s' '{"hookEventName":"Stop","conversationId":"off-agy-in-cc","fullyIdle":true}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT -u NEKO_SILENT \
  CLAUDECODE=1 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$SILENT_MOCK_AFPLAY" \
  "$DISPATCH" "Stop" >/dev/null
printf '%s' '{"hook_event_name":"Stop","session_id":"off-cc-in-agy"}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u CLAUDECODE -u CLAUDE_CODE_ENTRYPOINT -u NEKO_SILENT \
  ANTIGRAVITY_AGENT=1 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$SILENT_MOCK_AFPLAY" \
  "$DISPATCH" "Stop" >/dev/null
sleep 0.4
if [[ -f "$SILENT_AFPLAY_LOG" ]]; then
  echo "[test_hooks] 失败：离线 NEKO_SILENT=1 或跨工具嵌套误触发了 afplay" >&2
  exit 1
fi
printf '%s' '{"hookEventName":"Stop","conversationId":"off-force-ring","fullyIdle":true}' | \
  env -u ANTIGRAVITY_CONVERSATION_ID -u ANTIGRAVITY_ROOT_CONVERSATION_ID -u ANTIGRAVITY_AGENT \
  CLAUDECODE=1 NEKO_SILENT=0 NEKO_SOCK_PATH="$SILENT_SOCK" NEKO_OFFLINE_FALLBACK_FLAG_PATH="$OFFLINE_FLAG" NEKO_AFPLAY_BIN="$SILENT_MOCK_AFPLAY" \
  "$DISPATCH" "Stop" >/dev/null
for _ in $(seq 1 40); do
  [[ -s "$SILENT_AFPLAY_LOG" ]] && break
  sleep 0.05
done
[[ -s "$SILENT_AFPLAY_LOG" ]] || { echo "[test_hooks] 失败：离线 NEKO_SILENT=0 逃生阀未能放行 afplay" >&2; exit 1; }

echo "[test_hooks] 4/4 测试 CLI 接入脚本帮助路径、边界防护、UTF-8 BOM、CODEX_HOME 与极简 PATH..."
CLI_FAKE_HOME="$TMP_DIR/cli_home"
CLI_KIT="$TMP_DIR/Application Support/GeminiNekoPet/connect"
EMPTY_BIN="$TMP_DIR/empty_bin"
mkdir -p "$CLI_FAKE_HOME" "$CLI_KIT/scripts" "$EMPTY_BIN"
cp -R "$ROOT_DIR/plugin" "$CLI_KIT/plugin"
cp "$ROOT_DIR/scripts/install_claude_hook.sh" "$ROOT_DIR/scripts/install_codex_hook.sh" "$CLI_KIT/scripts/"
chmod +x "$CLI_KIT/scripts/install_claude_hook.sh" "$CLI_KIT/scripts/install_codex_hook.sh" "$CLI_KIT/plugin/hooks/dispatch.sh"

# 4a) 极简 PATH 下用 /bin/bash 执行双脚本 --help 与 --dry-run，不得出现 command not found
for sname in install_claude_hook.sh install_codex_hook.sh; do
  if ! HELP_MIN="$(env HOME="$CLI_FAKE_HOME" PATH="$EMPTY_BIN" /bin/bash "$CLI_KIT/scripts/$sname" --help 2>&1)"; then
    echo "[test_hooks] 失败：极简 PATH 下 $sname --help 非零退出：$HELP_MIN" >&2
    exit 1
  fi
  if echo "$HELP_MIN" | grep -q "command not found"; then
    echo "[test_hooks] 失败：极简 PATH 下 $sname --help 报错：$HELP_MIN" >&2
    exit 1
  fi
  if ! DRY_MIN="$(env HOME="$CLI_FAKE_HOME" PATH="$EMPTY_BIN" /bin/bash "$CLI_KIT/scripts/$sname" --dry-run 2>&1)"; then
    echo "[test_hooks] 失败：极简 PATH 下 $sname --dry-run 非零退出：$DRY_MIN" >&2
    exit 1
  fi
  if echo "$DRY_MIN" | grep -q "command not found"; then
    echo "[test_hooks] 失败：极简 PATH 下 $sname --dry-run 报错：$DRY_MIN" >&2
    exit 1
  fi
done

# 4b) 发布包带空格路径下 install_codex_hook.sh --help 不得出现 ./scripts/ 或错写 install_claude_hook.sh --apply 对应 .codex
CODEX_HELP="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_codex_hook.sh" --help)"
if echo "$CODEX_HELP" | grep -qF "./scripts/"; then
  echo "[test_hooks] 失败：install_codex_hook.sh --help 仍残留 ./scripts/ 路径：$CODEX_HELP" >&2
  exit 1
fi
if ! echo "$CODEX_HELP" | grep -Fq "\"$CLI_KIT/scripts/install_codex_hook.sh\" --apply"; then
  echo "[test_hooks] 失败：install_codex_hook.sh --help 未显示带引号的自身调用示例：$CODEX_HELP" >&2
  exit 1
fi
if ! echo "$CODEX_HELP" | grep -Fq "CODEX_HOME=/自定义路径 \"$CLI_KIT/scripts/install_codex_hook.sh\" --apply"; then
  echo "[test_hooks] 失败：install_codex_hook.sh --help 环境变量行未动态替换脚本路径：$CODEX_HELP" >&2
  exit 1
fi

# 4c) install_claude_hook.sh --tool trae --help 示例必含 --tool trae --apply；含 $ 与单引号目录使用单引号安全转义
TRAE_HELP="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --tool trae --help)"
echo "$TRAE_HELP" | grep -Fq "\"$CLI_KIT/scripts/install_claude_hook.sh\" --tool trae --apply" || { echo "[test_hooks] 失败：--tool trae --help 示例漏掉 --tool trae：$TRAE_HELP" >&2; exit 1; }

TRICKY_KIT="$TMP_DIR/O'Brien\$1/connect"
mkdir -p "$TRICKY_KIT/scripts"
cp -R "$ROOT_DIR/plugin" "$TRICKY_KIT/plugin"
cp "$ROOT_DIR/scripts/install_claude_hook.sh" "$ROOT_DIR/scripts/install_codex_hook.sh" "$TRICKY_KIT/scripts/"
TRICKY_HELP="$(env HOME="$CLI_FAKE_HOME" "$TRICKY_KIT/scripts/install_codex_hook.sh" --help)"
echo "$TRICKY_HELP" | grep -Fq "'$TMP_DIR/O'\"'\"'Brien\$1/connect/scripts/install_codex_hook.sh'" || { echo "[test_hooks] 失败：含单引号与 \$ 路径未按 Bash 3.2 安全单引号转义：$TRICKY_HELP" >&2; exit 1; }

# 4d) --settings 传入尾斜杠 / /. / /.. 目录路径，以及单级/两级父路径文件占用和失效软链父路径，均必须以非零拒绝且不落盘
for bad_path in "$TMP_DIR/nodir/" "$TMP_DIR/nodir/." "$TMP_DIR/nodir/.."; do
  if env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$bad_path" --create-dir --apply >/dev/null 2>&1; then
    echo "[test_hooks] 失败：文件夹路径 $bad_path 应被拒绝" >&2
    exit 1
  fi
done
[[ ! -e "$TMP_DIR/nodir" ]] || { echo "[test_hooks] 失败：被拒文件夹路径不应创建文件 $TMP_DIR/nodir" >&2; exit 1; }

BLOCKER_FILE="$TMP_DIR/parent_blocker"
printf 'x' > "$BLOCKER_FILE"
for blocked in "$BLOCKER_FILE/settings.json" "$BLOCKER_FILE/sub/settings.json"; do
  BLOCK_ERR="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$blocked" --dry-run 2>&1 || true)"
  echo "$BLOCK_ERR" | grep -q "同名普通文件占用" || { echo "[test_hooks] 失败：父路径文件占用 $blocked 报错不准确：$BLOCK_ERR" >&2; exit 1; }
  if env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$blocked" --create-dir --apply >/dev/null 2>&1; then
    echo "[test_hooks] 失败：父路径文件占用 $blocked 应拒绝 --apply" >&2
    exit 1
  fi
done
BROKEN_PARENT_LINK="$TMP_DIR/broken_parent_link"
ln -s "$TMP_DIR/no_such_target" "$BROKEN_PARENT_LINK"
BROKEN_LINK_ERR="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$BROKEN_PARENT_LINK/settings.json" --dry-run 2>&1 || true)"
echo "$BROKEN_LINK_ERR" | grep -q "失效的软链接" || { echo "[test_hooks] 失败：失效软链父路径未拦截：$BROKEN_LINK_ERR" >&2; exit 1; }

# 4e) CODEX_HOME 空白回退与末尾斜杠归一化；无目录预览附 --help 提示
BLANK_CODEX="$(env HOME="$CLI_FAKE_HOME" CODEX_HOME="   " "$CLI_KIT/scripts/install_codex_hook.sh" --dry-run 2>&1)"
echo "$BLANK_CODEX" | grep -Fq "目标路径：$CLI_FAKE_HOME/.codex/hooks.json" || { echo "[test_hooks] 失败：空白 CODEX_HOME 未回落默认路径：$BLANK_CODEX" >&2; exit 1; }
echo "$BLANK_CODEX" | grep -Fq "请加 --help" || { echo "[test_hooks] 失败：无目录预览缺少 --help 提示：$BLANK_CODEX" >&2; exit 1; }
SLASH_CODEX="$(env HOME="$CLI_FAKE_HOME" CODEX_HOME="$TMP_DIR/my codex///" "$CLI_KIT/scripts/install_codex_hook.sh" --dry-run 2>&1)"
echo "$SLASH_CODEX" | grep -Fq "目标路径：$TMP_DIR/my codex/hooks.json" || { echo "[test_hooks] 失败：CODEX_HOME 尾斜杠未归一化：$SLASH_CODEX" >&2; exit 1; }

# 4f) UTF-8 BOM 与纯 3 字节 BOM 空文件兼容，坏 JSON 不露英文底层报错；各家 --apply 打印对应生效提醒
mkdir -p "$CLI_FAKE_HOME/.claude" "$CLI_FAKE_HOME/.codex" "$CLI_FAKE_HOME/.trae-cn" "$CLI_FAKE_HOME/.workbuddy" "$CLI_FAKE_HOME/.qoder"
python3 - "$CLI_FAKE_HOME/.claude/settings.json" "$CLI_FAKE_HOME/.codex/hooks.json" "$CLI_FAKE_HOME/.workbuddy/bad.json" <<'PY'
import sys
open(sys.argv[1], "wb").write(b'\xef\xbb\xbf{"keep":"bom"}\n')
open(sys.argv[2], "wb").write(b'\xef\xbb\xbf')
open(sys.argv[3], "wb").write(b'\xef\xbb\xbf{broken')
PY
BAD_JSON_ERR="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$CLI_FAKE_HOME/.workbuddy/bad.json" --apply 2>&1 || true)"
echo "$BAD_JSON_ERR" | grep -q "第 1 行" || { echo "[test_hooks] 失败：坏 JSON 报错应含中文行列定位：$BAD_JSON_ERR" >&2; exit 1; }
if echo "$BAD_JSON_ERR" | grep -q "utf-8-sig"; then
  echo "[test_hooks] 失败：坏 JSON 报错不应暴露 utf-8-sig：$BAD_JSON_ERR" >&2
  exit 1
fi

OUT_CLAUDE="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --apply)"
echo "$OUT_CLAUDE" | grep -q "已经开着的 Claude Code 对话请重开" || { echo "[test_hooks] 失败：Claude --apply 缺重开对话提示：$OUT_CLAUDE" >&2; exit 1; }
OUT_CODEX="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_codex_hook.sh" --apply)"
echo "$OUT_CODEX" | grep -q "重新信任一次" || { echo "[test_hooks] 失败：Codex --apply 缺重新信任提示：$OUT_CODEX" >&2; exit 1; }
OUT_TRAE="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --tool trae --apply)"
echo "$OUT_TRAE" | grep -q "导入 CLAUDE 中的 Hooks 配置" || { echo "[test_hooks] 失败：Trae --apply 缺启用与防重提提示：$OUT_TRAE" >&2; exit 1; }
OUT_WB="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --tool workbuddy --apply)"
echo "$OUT_WB" | grep -q "完全退出（⌘Q）WorkBuddy" || { echo "[test_hooks] 失败：WorkBuddy --apply 缺完全退出提示：$OUT_WB" >&2; exit 1; }
OUT_QODER="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --tool qoder --apply)"
echo "$OUT_QODER" | grep -q "完全退出（⌘Q）Qoder" || { echo "[test_hooks] 失败：Qoder --apply 缺完全退出提示：$OUT_QODER" >&2; exit 1; }

# 4g) --tool trae --help 不重复打印两条 --tool trae --apply；--create-dir 无 --settings 给出提示；跨路径源码包（含空格）升级去重且卸载清空
TRAE_HELP_COUNT="$(printf '%s\n' "$TRAE_HELP" | grep -cF -- '--tool trae --apply')"
[[ "$TRAE_HELP_COUNT" -eq 1 ]] || { echo "[test_hooks] 失败：--tool trae --help 重复输出了 $TRAE_HELP_COUNT 条 --tool trae --apply" >&2; exit 1; }
CREATE_DIR_HINT="$(env HOME="$TMP_DIR/empty_home_for_hint" "$CLI_KIT/scripts/install_claude_hook.sh" --create-dir --apply 2>&1 || true)"
echo "$CREATE_DIR_HINT" | grep -q "仅配合 --settings" || { echo "[test_hooks] 失败：--create-dir 缺少 --settings 提示：$CREATE_DIR_HINT" >&2; exit 1; }

CROSS_SETTINGS="$TMP_DIR/cross_path_settings.json"
cat > "$CROSS_SETTINGS" <<'JSON'
{
  "hooks": {
    "Stop": [
      {"hooks": [{"type": "command", "command": "\"/Users/dev/Downloads/gemini-neko-pet-main/plugin/hooks/dispatch.sh\" Stop"}]},
      {"hooks": [{"type": "command", "command": "\"/Users/dev/Downloads/gemini-neko-pet-main 2/plugin/hooks/dispatch.sh\" Stop"}]},
      {"hooks": [{"type": "command", "command": "\"/Users/dev/Downloads/gemini-neko-pets/plugin/hooks/dispatch.sh\" Stop"}]},
      {"hooks": [{"type": "command", "command": "\"/Users/dev/Downloads/my-gemini-neko-pet/plugin/hooks/dispatch.sh\" Stop"}]}
    ]
  }
}
JSON
env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$CROSS_SETTINGS" --apply >/dev/null
python3 - "$CROSS_SETTINGS" "$CLI_KIT/plugin/hooks/dispatch.sh" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
cmds = [h["command"] for e in data["hooks"]["Stop"] for h in e.get("hooks", [])]
assert sum(1 for c in cmds if sys.argv[2] in c) == 1, f"正式 dispatch 应仅保留 1 条: {cmds}"
assert not any("gemini-neko-pet-main" in c for c in cmds), f"旧源码包路径未去重: {cmds}"
assert any("gemini-neko-pets/plugin/hooks/dispatch.sh" in c for c in cmds), f"第三方插件不应误删: {cmds}"
assert any("my-gemini-neko-pet/plugin/hooks/dispatch.sh" in c for c in cmds), f"前缀不同的第三方插件不应误删: {cmds}"
PY
env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$CROSS_SETTINGS" --uninstall >/dev/null
python3 - "$CROSS_SETTINGS" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
cmds = [h["command"] for e in data["hooks"]["Stop"] for h in e.get("hooks", [])]
assert cmds == [
    '"/Users/dev/Downloads/gemini-neko-pets/plugin/hooks/dispatch.sh" Stop',
    '"/Users/dev/Downloads/my-gemini-neko-pet/plugin/hooks/dispatch.sh" Stop',
], f"卸载后应仅剩第三方插件: {cmds}"
PY

# 4h) install_codex_hook.sh --help 第 3 条示例对齐 DISPLAY_CMD（含空格路径带引号），安装/卸载备份文案明确区分
CODEX_HELP_CHECK="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_codex_hook.sh" --help)"
echo "$CODEX_HELP_CHECK" | grep -qF 'install_codex_hook.sh" --tool trae --apply' || { echo "[test_hooks] 失败：install_codex_hook.sh --help 示例未对齐 DISPLAY_CMD：$CODEX_HELP_CHECK" >&2; exit 1; }
if echo "$CODEX_HELP_CHECK" | grep -qF 'install_claude_hook.sh'; then
  echo "[test_hooks] 失败：install_codex_hook.sh --help 不应残留 install_claude_hook.sh：$CODEX_HELP_CHECK" >&2
  exit 1
fi
CLAUDE_HELP_CHECK="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --help)"
echo "$CLAUDE_HELP_CHECK" | grep -qF 'install_claude_hook.sh" --tool trae --apply' || { echo "[test_hooks] 失败：install_claude_hook.sh --help 示例异常：$CLAUDE_HELP_CHECK" >&2; exit 1; }
BAK_SETTINGS="$TMP_DIR/bak_msg_settings.json"
printf '{}\n' > "$BAK_SETTINGS"
APPLY_BAK_OUT="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$BAK_SETTINGS" --apply)"
echo "$APPLY_BAK_OUT" | grep -qF "原配置已备份至：" || { echo "[test_hooks] 失败：--apply 缺少原配置备份提示：$APPLY_BAK_OUT" >&2; exit 1; }
UNINST_BAK_OUT="$(env HOME="$CLI_FAKE_HOME" "$CLI_KIT/scripts/install_claude_hook.sh" --settings "$BAK_SETTINGS" --uninstall)"
echo "$UNINST_BAK_OUT" | grep -qF "卸载前配置已备份至：" || { echo "[test_hooks] 失败：--uninstall 缺少卸载前备份区分提示：$UNINST_BAK_OUT" >&2; exit 1; }

echo "[test_hooks] 全部 Hook 端到端、离线兜底与 CLI 边界测试通过！"

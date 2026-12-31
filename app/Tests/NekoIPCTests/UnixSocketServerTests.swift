import Darwin
import Foundation
import NekoCore
import Testing
@testable import NekoIPC

private final class EventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [PetEvent] = []
    private let semaphore = DispatchSemaphore(value: 0)

    func append(_ event: PetEvent) {
        lock.lock()
        items.append(event)
        lock.unlock()
        semaphore.signal()
    }

    func waitForCount(_ count: Int, timeout: TimeInterval) -> [PetEvent] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            lock.lock()
            let current = items
            lock.unlock()
            if current.count >= count {
                return current
            }
            _ = semaphore.wait(timeout: .now() + 0.05)
        }
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class ResponseRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var responses: [String] = []

    func append(_ response: String) {
        lock.lock()
        responses.append(response)
        lock.unlock()
    }

    func snapshot() -> [String] {
        lock.lock()
        defer { lock.unlock() }
        return responses
    }
}

@Suite("NekoIPC Unix Socket 串行服务与压测矩阵")
struct UnixSocketServerTests {

    @Test("目录 0700、Socket 0600 权限及 POST /event 先回 200 再异步派发")
    func socketPermissionsAndEventDelivery() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-ipc-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockPath = tempDir.appendingPathComponent("neko.sock").path
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let collector = EventCollector()
        let deliverQueue = DispatchQueue(label: "test.ipc.deliver")
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: deliverQueue,
            onEvent: { event in
                collector.append(event)
            }
        )

        try server.start()
        defer { server.stop() }

        // 核验目录 0700 与 Socket 0600 权限
        var dirStat = stat()
        #expect(Darwin.lstat(tempDir.path, &dirStat) == 0)
        #expect((dirStat.st_mode & 0o777) == 0o700)

        var sockStat = stat()
        #expect(Darwin.lstat(sockPath, &sockStat) == 0)
        #expect((sockStat.st_mode & 0o777) == 0o600)

        // 发送合法 POST /event
        let payload = #"{"event":"Stop","conversationId":"ipc-1","project":"demo","message":"收到啦"}"#
        let resp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Type: application/json\r\nContent-Length: \(payload.utf8.count)\r\n\r\n\(payload)"
        )
        #expect(resp.contains("HTTP/1.1 200 OK"))
        #expect(resp.contains(#"{"ok":true}"#))

        let events = collector.waitForCount(1, timeout: 2.0)
        #expect(events.count == 1)
        #expect(events.first?.kind == .stop)
        #expect(events.first?.conversationId == "ipc-1")
        #expect(events.first?.message == "收到啦")

        // 非法 JSON 返回 400
        let badPayload = "not-json"
        let badResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(badPayload.utf8.count)\r\n\r\n\(badPayload)"
        )
        #expect(badResp.contains("HTTP/1.1 400 Bad Request"))

        // 未知路径返回 404
        let notFoundResp = try sendRawHTTP(
            to: sockPath,
            request: "GET /unknown HTTP/1.1\r\nHost: x\r\n\r\n"
        )
        #expect(notFoundResp.contains("HTTP/1.1 404 Not Found"))

        // 健康检查返回 200
        let healthResp = try sendRawHTTP(
            to: sockPath,
            request: "GET /health HTTP/1.1\r\nHost: x\r\n\r\n"
        )
        #expect(healthResp.contains("HTTP/1.1 200 OK"))

        // 停止后自动清理 socket 文件且新连接立即失败
        server.stop()
        #expect(!FileManager.default.fileExists(atPath: sockPath))
        #expect(connectSocket(path: sockPath) < 0)
    }

    @Test("20 路并发连接、超限 1.1MB 报文拦截、200KB 长回复直通与分片写入压测")
    func concurrentStressOversizedAndChunkedPayloads() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-stress-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockPath = tempDir.appendingPathComponent("neko.sock").path
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let collector = EventCollector()
        let deliverQueue = DispatchQueue(label: "test.ipc.stress.deliver")
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: deliverQueue,
            onEvent: { event in
                collector.append(event)
            }
        )
        try server.start()
        defer { server.stop() }

        // 1) 超限 1.1MB 报文必须被拒绝（413），且不能打挂服务
        let hugeBody = "{\"event\":\"Stop\",\"message\":\"" + String(repeating: "A", count: 1_100_000) + "\"}"
        let hugeResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(hugeBody.utf8.count)\r\n\r\n\(hugeBody)"
        )
        #expect(hugeResp.contains("HTTP/1.1 413 Payload Too Large") || hugeResp.isEmpty)

        // 1b) 200KB 长回复 Stop 载荷（真实长对话场景）必须被完整接收解析，绝不再被 64KB 误杀
        let longReply = String(repeating: "很长的代码报告。", count: 10_000) // ~240KB UTF-8
        let longStopBody = #"{"hook_event_name":"Stop","session_id":"long-reply-1","last_assistant_message":""# + longReply + #""}"#
        let longStopResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(longStopBody.utf8.count)\r\n\r\n\(longStopBody)"
        )
        #expect(longStopResp.contains("HTTP/1.1 200 OK"))

        // 2) 分片写入（Header 与 Body 分包发送）必须正确重组
        let chunkBody = #"{"hookEventName":"PreToolUse","conversationId":"chunk-1","toolCall":{"id":"c1","name":"run_command"}}"#
        let chunkResp = try sendChunkedHTTP(
            to: sockPath,
            chunks: [
                "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(chunkBody.utf8.count)\r\n\r\n",
                chunkBody
            ]
        )
        #expect(chunkResp.contains("HTTP/1.1 200 OK"))

        // 3) 20 路并发连接同时推送 Stop，全部返回 200 且事件零丢失
        let totalConcurrent = 20
        let group = DispatchGroup()
        let recorder = ResponseRecorder()
        let workQueue = DispatchQueue(label: "test.ipc.stress.clients", attributes: .concurrent)

        for i in 0..<totalConcurrent {
            group.enter()
            workQueue.async {
                defer { group.leave() }
                let payload = #"{"hookEventName":"Stop","conversationId":"stress-\#(i)","terminationReason":"NO_TOOL_CALL"}"#
                let req = "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(payload.utf8.count)\r\n\r\n\(payload)"
                if let resp = try? sendRawHTTP(to: sockPath, request: req) {
                    recorder.append(resp)
                }
            }
        }
        #expect(group.wait(timeout: .now() + 5.0) == .success)

        let allResponses = recorder.snapshot()
        #expect(allResponses.count == totalConcurrent)
        #expect(allResponses.allSatisfy { $0.contains("HTTP/1.1 200 OK") })

        let delivered = collector.waitForCount(totalConcurrent + 2, timeout: 3.0)
        #expect(delivered.count == totalConcurrent + 2)
        #expect(delivered.contains { $0.conversationId == "long-reply-1" && $0.kind == .stop })
    }

    @Test("空请求体靠 X-Neko-Event 兜底、慢连接受总时限约束、低限额拦截与多实例 inode 归属保护")
    func emptyBodyHeaderFallbackSlowClientCapAndInodeOwnership() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-hard-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockPath = tempDir.appendingPathComponent("neko.sock").path
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let collector = EventCollector()
        let deliverQueue = DispatchQueue(label: "test.ipc.hard.deliver")
        let server1 = UnixSocketServer(
            socketPath: sockPath,
            maxRequestBytes: 64 * 1024,
            requestReadTimeoutMs: 180,
            dispatchQueue: deliverQueue,
            onEvent: { collector.append($0) }
        )
        try server1.start()

        // 1) 空 body 但带 X-Neko-Event: Stop 应成功解析（兼容在线零落盘管道直传空 stdin）
        let emptyResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Event: Stop\r\nContent-Length: 0\r\n\r\n"
        )
        #expect(emptyResp.contains("HTTP/1.1 200 OK"))
        let got = collector.waitForCount(1, timeout: 1.5)
        #expect(got.first?.kind == .stop)

        // 2) 显式 64KB 限额下，70KB 载荷仍被 413 拒绝
        let over64K = "{\"event\":\"Stop\",\"message\":\"" + String(repeating: "B", count: 70_000) + "\"}"
        let overResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(over64K.utf8.count)\r\n\r\n\(over64K)"
        )
        #expect(overResp.contains("HTTP/1.1 413 Payload Too Large") || overResp.isEmpty)

        // 3) 恶意慢连接只发半截头不发体：受 180ms 总时限快速断开，不长时间阻塞后续请求
        let slowFD = connectSocket(path: sockPath)
        #expect(slowFD >= 0)
        let partial = Data("POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: 500\r\n\r\n{\"a\":".utf8)
        partial.withUnsafeBytes { raw in
            if let base = raw.baseAddress { _ = Darwin.write(slowFD, base, partial.count) }
        }
        let started = Date()
        let followResp = try sendRawHTTP(
            to: sockPath,
            request: "GET /health HTTP/1.1\r\nHost: x\r\n\r\n"
        )
        let elapsed = Date().timeIntervalSince(started)
        Darwin.close(slowFD)
        #expect(followResp.contains("HTTP/1.1 200 OK"))
        #expect(elapsed < 0.8)

        // 4) 第二个实例覆盖同一路径后，旧实例 stop() 绝不能误删新实例的 socket 文件
        let server2 = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: deliverQueue,
            onEvent: { collector.append($0) }
        )
        try server2.start()
        defer { server2.stop() }
        server1.stop()
        #expect(FileManager.default.fileExists(atPath: sockPath))
        let healthAfterOldStop = try sendRawHTTP(
            to: sockPath,
            request: "GET /health HTTP/1.1\r\nHost: x\r\n\r\n"
        )
        #expect(healthAfterOldStop.contains("HTTP/1.1 200 OK"))
    }

    private func connectSocket(path: String) -> Int32 {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return -1 }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.initializeMemory(as: UInt8.self, repeating: 0)
            for (i, b) in bytes.enumerated() {
                raw[i] = b
            }
        }

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if res != 0 {
            Darwin.close(fd)
            return -1
        }
        return fd
    }

    @Test("UnixSocketClient.sendWake 可短超时唤醒运行中实例，无监听时快速返回 false")
    func clientSendWakeDeliveryAndMissingSocketFallback() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-wake-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockPath = tempDir.appendingPathComponent("neko.sock").path
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 未启动服务时快速失败不阻塞
        #expect(UnixSocketClient.sendWake(socketPath: sockPath, timeoutMs: 150) == false)

        let collector = EventCollector()
        let deliverQueue = DispatchQueue(label: "test.ipc.wake")
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: deliverQueue,
            onEvent: { event in
                collector.append(event)
            }
        )
        try server.start()
        defer { server.stop() }

        let woke = UnixSocketClient.sendWake(socketPath: sockPath, timeoutMs: 300)
        #expect(woke == true)

        let events = collector.waitForCount(1, timeout: 1.5)
        #expect(events.count == 1)
        #expect(events.first?.kind == .wake)
    }

    @Test("SubagentTranscriptDetector 正向识别 SYSTEM/SYSTEM_SDK 子智能体，绝不误杀主会话或 Claude Code，并经 IPC 端到端透传")
    func subagentTranscriptDetectionAndIPCPropagation() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-subagent-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sysTranscript = tempDir.appendingPathComponent("sub_sys.jsonl")
        let sdkTranscript = tempDir.appendingPathComponent("sub_sdk.jsonl")
        let mainTranscript = tempDir.appendingPathComponent("main.jsonl")
        let claudeTranscript = tempDir.appendingPathComponent("claude.jsonl")
        let hugeTranscript = tempDir.appendingPathComponent("huge_sub.jsonl")

        try Data("{\"step_index\":0,\"source\":\"SYSTEM\",\"type\":\"SYSTEM_MESSAGE\"}\n{\"step_index\":1,\"type\":\"PLANNER_RESPONSE\"}\n".utf8).write(to: sysTranscript)
        try Data("{\"step_index\":0,\"source\":\"SYSTEM_SDK\",\"type\":\"SYSTEM_MESSAGE\"}\n".utf8).write(to: sdkTranscript)
        try Data("{\"step_index\":0,\"source\":\"USER_EXPLICIT\",\"type\":\"USER_INPUT\"}\n{\"step_index\":1,\"source\":\"SYSTEM\",\"type\":\"SYSTEM_MESSAGE\"}\n".utf8).write(to: mainTranscript)
        try Data("{\"type\":\"file-history-snapshot\",\"messageId\":\"m1\"}\n".utf8).write(to: claudeTranscript)
        // 首行本身 > 12KB（复现真实长 Prompt 子智能体 > 8KB 首行场景）
        let longPrompt = String(repeating: "甲", count: 4_500) // ~13.5KB UTF-8
        let hugeBody = "{\"step_index\":0,\"source\":\"SYSTEM\",\"type\":\"SYSTEM_MESSAGE\",\"content\":\"\(longPrompt)\"}\n{\"step_index\":1}\n"
        try Data(hugeBody.utf8).write(to: hugeTranscript)

        let detector = SubagentTranscriptDetector()
        #expect(detector.resolveIsSubagent(conversationId: "c-sys", transcriptPath: sysTranscript.path, explicitHint: false) == true)
        #expect(detector.resolveIsSubagent(conversationId: "c-sdk", transcriptPath: sdkTranscript.path, explicitHint: false) == true)
        #expect(detector.resolveIsSubagent(conversationId: "c-main", transcriptPath: mainTranscript.path, explicitHint: false) == false)
        #expect(detector.resolveIsSubagent(conversationId: "c-claude", transcriptPath: claudeTranscript.path, explicitHint: false) == false)
        #expect(detector.resolveIsSubagent(conversationId: "c-huge", transcriptPath: hugeTranscript.path, explicitHint: false) == true)
        // 非常规文件（如目录）必须安全跳过并返回 false
        #expect(detector.resolveIsSubagent(conversationId: "c-dir", transcriptPath: tempDir.path, explicitHint: false) == false)
        // 缺省哨兵 ID "default" 绝不写缓存，前后分别传子智能体/主会话互不污染
        #expect(detector.resolveIsSubagent(conversationId: "default", transcriptPath: sysTranscript.path, explicitHint: false) == true)
        #expect(detector.resolveIsSubagent(conversationId: "default", transcriptPath: mainTranscript.path, explicitHint: false) == false)
        // 缺失文件 fail-open 返回 false，且不污染缓存（稍后文件落盘可正确识别）
        let delayedPath = tempDir.appendingPathComponent("delayed.jsonl")
        #expect(detector.resolveIsSubagent(conversationId: "c-delayed", transcriptPath: delayedPath.path, explicitHint: false) == false)
        try Data("{\"step_index\":0,\"source\":\"SYSTEM\",\"type\":\"SYSTEM_MESSAGE\"}\n".utf8).write(to: delayedPath)
        #expect(detector.resolveIsSubagent(conversationId: "c-delayed", transcriptPath: delayedPath.path, explicitHint: false) == true)

        // 端到端 IPC：验证 X-Neko-Is-Subagent 头与 transcriptPath 自动识别均正确附加到 PetEvent
        let sockPath = tempDir.appendingPathComponent("neko.sock").path
        let collector = EventCollector()
        let deliverQueue = DispatchQueue(label: "test.ipc.subagent")
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: deliverQueue,
            onEvent: { collector.append($0) }
        )
        try server.start()
        defer { server.stop() }

        let p1 = #"{"hookEventName":"Stop","conversationId":"ipc-sub-hdr","terminationReason":"NO_TOOL_CALL","fullyIdle":true}"#
        let r1 = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Is-Subagent: 1\r\nContent-Length: \(p1.utf8.count)\r\n\r\n\(p1)"
        )
        #expect(r1.contains("HTTP/1.1 200 OK"))

        let escapedPath = sdkTranscript.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let p2 = "{\"hookEventName\":\"Stop\",\"conversationId\":\"ipc-sub-file\",\"transcriptPath\":\"\(escapedPath)\",\"terminationReason\":\"NO_TOOL_CALL\",\"fullyIdle\":true}"
        let r2 = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: \(p2.utf8.count)\r\n\r\n\(p2)"
        )
        #expect(r2.contains("HTTP/1.1 200 OK"))

        let delivered = collector.waitForCount(2, timeout: 2.0)
        #expect(delivered.count == 2)
        #expect(delivered.first(where: { $0.conversationId == "ipc-sub-hdr" })?.isSubagent == true)
        #expect(delivered.first(where: { $0.conversationId == "ipc-sub-file" })?.isSubagent == true)
    }

    @Test("Antigravity 的最后一条回复：从记录末尾读；这一轮还没写进来就不显示，别拿上一轮的")
    func antigravityReplyComesFromTranscriptTail() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("neko-reply-\(UUID().uuidString).jsonl")
        defer { try? FileManager.default.removeItem(at: file) }
        let padding = #"{"type":"GENERIC","content":""# + String(repeating: "甲", count: 60_000) + #""}"# + "\n"
        let answered = padding + #"{"type":"USER_INPUT","content":"改一下"}"# + "\n" + #"{"type":"PLANNER_RESPONSE","content":"改好了。"}"# + "\n"
        try Data(answered.utf8).write(to: file)
        #expect(AntigravityReplyReader.lastReply(atPath: file.path) == "改好了。")
        try Data((answered + #"{"type":"USER_INPUT","content":"再改"}"# + "\n").utf8).write(to: file)
        #expect(AntigravityReplyReader.lastReply(atPath: file.path) == nil)
        #expect(AntigravityReplyReader.lastReply(atPath: file.path + ".none") == nil)
        #expect(AntigravityReplyReader.lastReply(atPath: NSTemporaryDirectory()) == nil)
    }

    @Test("400 解析异常返回中文错误并触发脱敏 onReject 回调；空 body + Header 不再误判为 Antigravity")
    func rejectAuditAndNeutralEmptyBodyFallback() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-rej-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sockPath = dir.appendingPathComponent("neko.sock").path
        let collector = EventCollector()
        let rejectBox = RejectCodeCollector()
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: DispatchQueue(label: "test.ipc.reject"),
            onEvent: { collector.append($0) },
            onReject: { rejectBox.append($0) }
        )
        try server.start()
        defer { server.stop() }

        // 1) 脏 JSON 返回可读中文提示（绝不裸露 NekoCore.PetEventParseError）并回调 invalid_json
        let badResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: 7\r\n\r\n{broken"
        )
        #expect(badResp.contains("HTTP/1.1 400 Bad Request"))
        #expect(badResp.contains("合法 JSON"))
        #expect(!badResp.contains("PetEventParseError"))
        let codes = rejectBox.waitForCount(1, timeout: 1.5)
        #expect(codes == ["invalid_json"])

        // 2) 空 body + X-Neko-Event: Stop 正常解析为 .stop，但 agent 必须为 nil（不再误算为 antigravity）
        let emptyResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Event: Stop\r\nContent-Length: 0\r\n\r\n"
        )
        #expect(emptyResp.contains("HTTP/1.1 200 OK"))
        let events = collector.waitForCount(1, timeout: 1.5)
        #expect(events.count == 1)
        #expect(events[0].kind == .stop)
        #expect(events[0].agent == nil)
    }

    @Test("超限 Content-Length（含接近 Int.max 防溢出）稳定返回 413 并触发 payload_too_large 审计，服务持续可用")
    func oversizedContentLengthReturns413AndPreventsOverflow() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-413-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let sockPath = dir.appendingPathComponent("neko.sock").path
        let rejectBox = RejectCodeCollector()
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: DispatchQueue(label: "test.ipc.413"),
            onEvent: { _ in },
            onReject: { rejectBox.append($0) }
        )
        try server.start()
        defer { server.stop() }

        // 1) 常规超限 Content-Length：小报文头无写端 BrokenPipe 竞态，稳定收到 413 与审计回调
        let resp413 = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: 2000000\r\n\r\n"
        )
        #expect(resp413.contains("HTTP/1.1 413 Payload Too Large"))
        #expect(resp413.contains(#"{"ok":false,"error":"payload_too_large"}"#))
        let codes = rejectBox.waitForCount(1, timeout: 1.5)
        #expect(codes == ["payload_too_large"])

        // 2) 接近 Int.max 的恶意 Content-Length：绝不触发加法整数溢出崩溃，返回 413 且服务保持健康
        let overflowResp = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nContent-Length: 9223372036854775800\r\n\r\n"
        )
        #expect(overflowResp.contains("HTTP/1.1 413 Payload Too Large"))
        #expect(overflowResp.contains(#"{"ok":false,"error":"payload_too_large"}"#))

        let healthResp = try sendRawHTTP(
            to: sockPath,
            request: "GET /health HTTP/1.1\r\nHost: x\r\n\r\n"
        )
        #expect(healthResp.contains("HTTP/1.1 200 OK"))
    }

    @Test("跨工具环境变量标记、进程树无头探测与 NEKO_SILENT=0 逃生阀协同（绝不误杀 agent=nil 且保留原生子智能体）")
    func envMarkersProcessAncestryAndForceNotifyEscapeHatch() throws {
        struct MockInspector: ProcessInspecting {
            func basicInfo(pid: Int32) -> (identity: ProcessIdentity, ppid: Int32, executablePath: String)? {
                switch pid {
                case 9001: return (.init(pid: 9001, startTimeSec: 1, startTimeUsec: 0), 9000, "/bin/sh")
                case 9000: return (.init(pid: 9000, startTimeSec: 1, startTimeUsec: 0), 1, "/Users/dev/.local/bin/agy")
                default: return nil
                }
            }
            func parsedArgs(pid: Int32) -> (argv0Base: String?, tokens: [SafeArgToken])? {
                if pid == 9000 {
                    return ("agy", [.flagWithValue("--print", nil)])
                }
                return nil
            }
        }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("neko-ipc-silent-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let sockPath = tempDir.appendingPathComponent("neko.sock").path
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let collector = EventCollector()
        let deliverQueue = DispatchQueue(label: "test.ipc.silent")
        let server = UnixSocketServer(
            socketPath: sockPath,
            dispatchQueue: deliverQueue,
            processAncestryDetector: ProcessAncestryDetector(inspector: MockInspector()),
            onEvent: { collector.append($0) }
        )
        try server.start()
        defer { server.stop() }

        // 1) Antigravity + X-Neko-Env-Markers: claude -> envNested
        let p1 = #"{"hookEventName":"Stop","conversationId":"s-env-1","fullyIdle":true}"#
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Env-Markers: claude,agy_agent\r\nContent-Length: \(p1.utf8.count)\r\n\r\n\(p1)"
        )

        // 2) Claude Code + X-Neko-Env-Markers: agy_agent -> envNested
        let p2 = #"{"hook_event_name":"Stop","session_id":"s-env-2","transcript_path":"/Users/dev/.claude/projects/x/t.jsonl"}"#
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Env-Markers: agy_agent\r\nContent-Length: \(p2.utf8.count)\r\n\r\n\(p2)"
        )

        // 3) 空 body + X-Neko-Event（agent == nil）+ agy_agent 标记 -> 绝不误杀 Antigravity 自身
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Event: Stop\r\nX-Neko-Env-Markers: agy_agent\r\nContent-Length: 0\r\n\r\n"
        )

        // 4) 无 env 标记，仅凭 X-Neko-Hook-PID: 9001 命中 agy --print -> procHeadless
        let p4 = #"{"hookEventName":"Stop","conversationId":"s-proc-1","fullyIdle":true}"#
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Hook-PID: 9001\r\nContent-Length: \(p4.utf8.count)\r\n\r\n\(p4)"
        )

        // 5) NEKO_SILENT=0（X-Neko-Force-Notify: 1）跳过自动静默，但仍保留原生子智能体（X-Neko-Is-Subagent: 1）
        let p5 = #"{"hookEventName":"Stop","conversationId":"s-force-1","fullyIdle":true}"#
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Force-Notify: 1\r\nX-Neko-Env-Markers: claude\r\nX-Neko-Hook-PID: 9001\r\nContent-Length: \(p5.utf8.count)\r\n\r\n\(p5)"
        )

        let p6 = #"{"hookEventName":"Stop","conversationId":"s-force-sub","fullyIdle":true}"#
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Force-Notify: 1\r\nX-Neko-Is-Subagent: 1\r\nContent-Length: \(p6.utf8.count)\r\n\r\n\(p6)"
        )

        // 6) 不存在的异常 PID -> fail-open 不静默
        let p7 = #"{"hookEventName":"Stop","conversationId":"s-bad-pid","fullyIdle":true}"#
        _ = try sendRawHTTP(
            to: sockPath,
            request: "POST /event HTTP/1.1\r\nHost: x\r\nX-Neko-Hook-PID: 999999\r\nContent-Length: \(p7.utf8.count)\r\n\r\n\(p7)"
        )

        let events = collector.waitForCount(7, timeout: 2.0)
        #expect(events.count == 7)
        #expect(events.first(where: { $0.conversationId == "s-env-1" })?.silenceReason == .envNested)
        #expect(events.first(where: { $0.conversationId == "s-env-2" })?.silenceReason == .envNested)
        #expect(events.first(where: { $0.conversationId == "default" })?.silenceReason == nil)
        #expect(events.first(where: { $0.conversationId == "s-proc-1" })?.silenceReason == .procHeadless)
        #expect(events.first(where: { $0.conversationId == "s-force-1" })?.silenceReason == nil)
        #expect(events.first(where: { $0.conversationId == "s-force-1" })?.isSubagent == false)
        #expect(events.first(where: { $0.conversationId == "s-force-sub" })?.isSubagent == true)
        #expect(events.first(where: { $0.conversationId == "s-bad-pid" })?.silenceReason == nil)
    }

    private final class RejectCodeCollector: @unchecked Sendable {
        private let lock = NSLock()
        private let sem = DispatchSemaphore(value: 0)
        private var items: [String] = []
        func append(_ code: String) {
            lock.lock()
            items.append(code)
            lock.unlock()
            sem.signal()
        }
        func waitForCount(_ count: Int, timeout: TimeInterval) -> [String] {
            let deadline = Date().addingTimeInterval(timeout)
            while true {
                lock.lock()
                let snap = items
                lock.unlock()
                if snap.count >= count || Date() >= deadline { return snap }
                _ = sem.wait(timeout: .now() + 0.05)
            }
        }
    }

    private func sendRawHTTP(to socketPath: String, request: String) throws -> String {
        try sendChunkedHTTP(to: socketPath, chunks: [request])
    }

    private func sendChunkedHTTP(to socketPath: String, chunks: [String]) throws -> String {
        let fd = connectSocket(path: socketPath)
        #expect(fd >= 0)
        defer { Darwin.close(fd) }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        for (index, chunk) in chunks.enumerated() {
            let reqData = Data(chunk.utf8)
            reqData.withUnsafeBytes { raw in
                if let base = raw.baseAddress {
                    _ = Darwin.write(fd, base, reqData.count)
                }
            }
            if index + 1 < chunks.count {
                usleep(10_000)
            }
        }

        var response = Data()
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &buf, buf.count)
            if n > 0 {
                response.append(buf, count: n)
            } else {
                break
            }
        }
        return String(decoding: response, as: UTF8.self)
    }
}

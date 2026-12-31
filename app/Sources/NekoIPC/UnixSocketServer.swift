import Darwin
import Foundation
import NekoCore

/// IPC 固定路径结构常量
public enum NekoIPCDefaults {
    public static var socketDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/GeminiNekoPet", isDirectory: true)
    }

    public static var socketPath: String {
        socketDirectoryURL.appendingPathComponent("neko.sock").path
    }
}

public enum UnixSocketServerError: Error, Sendable, CustomStringConvertible {
    case pathTooLong(String)
    case directoryCreationFailed(String, String)
    case permissionFailed(String, Int32)
    case existingNonSocketFile(String)
    case socketCreationFailed(Int32)
    case bindFailed(Int32)
    case listenFailed(Int32)

    public var description: String {
        switch self {
        case .pathTooLong(let path):
            return "Unix Socket 路径超过系统限制（103 字节）: \(path)"
        case .directoryCreationFailed(let path, let reason):
            return "创建 Socket 目录失败 \(path): \(reason)"
        case .permissionFailed(let path, let code):
            return "设置权限失败 \(path): errno=\(code)"
        case .existingNonSocketFile(let path):
            return "目标路径已存在非 Socket 文件，拒绝覆盖: \(path)"
        case .socketCreationFailed(let code):
            return "创建 AF_UNIX Socket 失败: errno=\(code)"
        case .bindFailed(let code):
            return "绑定 Socket 失败: errno=\(code)"
        case .listenFailed(let code):
            return "监听 Socket 失败: errno=\(code)"
        }
    }
}

/// POSIX AF_UNIX 串行事件服务
/// 约束：目录权限 0700、Socket 权限 0600；收到合法 POST /event 后先毫秒级回 200 OK，再异步派发给业务层。
public final class UnixSocketServer: @unchecked Sendable {
    public typealias EventHandler = @Sendable (PetEvent) -> Void
    public typealias ErrorLogger = @Sendable (String) -> Void

    /// 单请求默认上限 1 MB（覆盖长回复 Stop 载荷且可完整解析全部字段，防 >64KB 漏报或盲合成误报）
    public static let defaultMaxRequestBytes = 1024 * 1024
    /// 单连接读取总时限（毫秒），在串行保序前提下彻底防止慢连接长时间阻塞并发 Hook
    public static let defaultRequestReadTimeoutMs = 400

    public let socketPath: String
    private let maxRequestBytes: Int
    private let requestReadTimeoutMs: Int
    private let ioQueue: DispatchQueue
    private let postAckQueue: DispatchQueue
    private let dispatchQueue: DispatchQueue
    private let onEvent: EventHandler
    private let onError: ErrorLogger
    private let onReject: (@Sendable (String) -> Void)?
    private let subagentDetector = SubagentTranscriptDetector()
    private let processAncestryDetector: ProcessAncestryDetector

    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var boundSocketID: (dev: dev_t, ino: ino_t)?
    private var isRunning = false
    private var lastRejectNotifyUptimeNs: UInt64 = 0

    public init(
        socketPath: String = NekoIPCDefaults.socketPath,
        maxRequestBytes: Int = UnixSocketServer.defaultMaxRequestBytes,
        requestReadTimeoutMs: Int = UnixSocketServer.defaultRequestReadTimeoutMs,
        dispatchQueue: DispatchQueue = .main,
        processAncestryDetector: ProcessAncestryDetector = ProcessAncestryDetector(),
        onEvent: @escaping EventHandler,
        onReject: (@Sendable (String) -> Void)? = nil,
        onError: @escaping ErrorLogger = { message in
            fputs("[NekoIPC] \(message)\n", stderr)
        }
    ) {
        self.socketPath = socketPath
        self.maxRequestBytes = max(1024, maxRequestBytes)
        self.requestReadTimeoutMs = max(50, min(5000, requestReadTimeoutMs))
        self.ioQueue = DispatchQueue(label: "io.github.gemini-neko-pet.ipc.serial", qos: .userInteractive)
        self.postAckQueue = DispatchQueue(label: "io.github.gemini-neko-pet.ipc.post-ack", qos: .userInteractive)
        self.dispatchQueue = dispatchQueue
        self.processAncestryDetector = processAncestryDetector
        self.onEvent = onEvent
        self.onReject = onReject
        self.onError = onError
    }

    deinit {
        // WHY-NOT: deinit 可能在 ioQueue 上执行（如 drainPendingConnections 持有最后一个弱引用释放），
        // 严禁在此调用 ioQueue.sync 导致同队列自锁崩溃；改为直接取消 source 并按归属 inode 校验清理。
        isRunning = false
        acceptSource?.cancel()
        acceptSource = nil
        serverFD = -1
        if let expected = boundSocketID {
            boundSocketID = nil
            Self.removeSocketFileIfOwned(at: socketPath, expected: expected)
        }
    }

    public func start() throws {
        try ioQueue.sync {
            if isRunning { return }
            try prepareDirectoryAndSocketPath()

            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            guard fd >= 0 else {
                throw UnixSocketServerError.socketCreationFailed(errno)
            }
            _ = Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC)

            var noSigPipe: Int32 = 1
            _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)

            let pathBytes = Array(socketPath.utf8)
            let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
            guard pathBytes.count <= maxLen else {
                Darwin.close(fd)
                throw UnixSocketServerError.pathTooLong(socketPath)
            }

            withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
                rawBuffer.initializeMemory(as: UInt8.self, repeating: 0)
                for (index, byte) in pathBytes.enumerated() {
                    rawBuffer[index] = byte
                }
            }

            let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.bind(fd, sockPtr, addrLen)
                }
            }
            guard bindResult == 0 else {
                let code = errno
                Darwin.close(fd)
                throw UnixSocketServerError.bindFailed(code)
            }

            // 严格收紧 Socket 文件权限为仅当前用户可读写（0600）
            guard Darwin.chmod(socketPath, 0o600) == 0 else {
                let code = errno
                Darwin.close(fd)
                Darwin.unlink(socketPath)
                throw UnixSocketServerError.permissionFailed(socketPath, code)
            }

            var boundStat = stat()
            if Darwin.lstat(socketPath, &boundStat) == 0, (boundStat.st_mode & S_IFMT) == S_IFSOCK {
                self.boundSocketID = (dev: boundStat.st_dev, ino: boundStat.st_ino)
            } else {
                self.boundSocketID = nil
            }

            // 监听 fd 设为非阻塞，配合 DispatchSourceRead 实现零死锁干净退出
            let flags = Darwin.fcntl(fd, F_GETFL, 0)
            if flags >= 0 {
                _ = Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }

            guard Darwin.listen(fd, 32) == 0 else {
                let code = errno
                Darwin.close(fd)
                Darwin.unlink(socketPath)
                throw UnixSocketServerError.listenFailed(code)
            }

            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: ioQueue)
            source.setEventHandler { [weak self] in
                self?.drainPendingConnections()
            }
            source.setCancelHandler {
                Darwin.close(fd)
            }

            self.serverFD = fd
            self.acceptSource = source
            self.isRunning = true
            source.resume()
        }
    }

    public func stop() {
        ioQueue.sync {
            guard isRunning else { return }
            isRunning = false
            acceptSource?.cancel()
            acceptSource = nil
            serverFD = -1
            let expected = boundSocketID
            boundSocketID = nil
            Self.removeSocketFileIfOwned(at: socketPath, expected: expected)
        }
    }

    private func prepareDirectoryAndSocketPath() throws {
        let dirURL = URL(fileURLWithPath: socketPath).deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
        } catch {
            throw UnixSocketServerError.directoryCreationFailed(dirURL.path, error.localizedDescription)
        }

        // WHY-NOT: 必须显式收紧目录权限为 0700，避免多用户环境下其他本地账号嗅探或伪造事件。
        guard Darwin.chmod(dirURL.path, 0o700) == 0 else {
            throw UnixSocketServerError.permissionFailed(dirURL.path, errno)
        }

        var st = stat()
        if Darwin.lstat(socketPath, &st) == 0 {
            if (st.st_mode & S_IFMT) == S_IFSOCK {
                Darwin.unlink(socketPath)
            } else {
                throw UnixSocketServerError.existingNonSocketFile(socketPath)
            }
        }
    }

    /// 仅当路径仍指向本实例绑定的同一个 Socket inode 时才删除，防止多实例误删新实例的监听文件
    private static func removeSocketFileIfOwned(at path: String, expected: (dev: dev_t, ino: ino_t)?) {
        guard let expected else { return }
        var st = stat()
        if Darwin.lstat(path, &st) == 0,
           (st.st_mode & S_IFMT) == S_IFSOCK,
           st.st_dev == expected.dev,
           st.st_ino == expected.ino {
            Darwin.unlink(path)
        }
    }

    private func drainPendingConnections() {
        guard isRunning, serverFD >= 0 else { return }
        while true {
            var clientAddr = sockaddr_un()
            var clientLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(serverFD, sockPtr, &clientLen)
                }
            }
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR {
                    break
                }
                onError("accept 失败: errno=\(errno)")
                break
            }
            handleClient(fd: clientFD)
        }
    }

    private func handleClient(fd: Int32) {
        defer { Darwin.close(fd) }
        _ = Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC)

        // WHY-NOT: macOS/BSD 的 accept() 会继承监听 fd 的 O_NONBLOCK 标志；
        // 必须清除 clientFD 的 O_NONBLOCK 并配合 poll 总时限与 SO_RCVTIMEO/SO_SNDTIMEO，否则分片写入会误判残包 400。
        let clientFlags = Darwin.fcntl(fd, F_GETFL, 0)
        if clientFlags >= 0 && (clientFlags & O_NONBLOCK) != 0 {
            _ = Darwin.fcntl(fd, F_SETFL, clientFlags & ~O_NONBLOCK)
        }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var timeout = timeval(
            tv_sec: requestReadTimeoutMs / 1000,
            tv_usec: __darwin_suseconds_t((requestReadTimeoutMs % 1000) * 1000)
        )
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        let request: HTTPRequest
        switch readHTTPRequest(from: fd) {
        case .ok(let parsed):
            request = parsed
        case .emptyEOF:
            sendHTTPResponse(fd: fd, status: "400 Bad Request", body: #"{"ok":false,"error":"invalid_http_request"}"#)
            return
        case .rejected(let code):
            if code == "payload_too_large" {
                sendHTTPResponse(fd: fd, status: "413 Payload Too Large", body: #"{"ok":false,"error":"payload_too_large"}"#)
            } else {
                sendHTTPResponse(fd: fd, status: "400 Bad Request", body: #"{"ok":false,"error":"invalid_http_request"}"#)
            }
            notifyReject(code: code)
            return
        }

        let cleanPath = request.path.split(separator: "?", maxSplits: 1).first.map(String.init) ?? request.path

        if request.method == "GET" && cleanPath == "/health" {
            sendHTTPResponse(fd: fd, status: "200 OK", body: #"{"ok":true,"service":"gemini-neko-pet"}"#)
            return
        }

        guard request.method == "POST" && cleanPath == "/event" else {
            sendHTTPResponse(fd: fd, status: "404 Not Found", body: #"{"ok":false,"error":"not_found"}"#)
            return
        }

        do {
            let sourceApp = request.headers["x-neko-source-app"]
            let headerSubagent = request.headers["x-neko-is-subagent"] == "1"
            let forceNotify = request.headers["x-neko-force-notify"] == "1"
            let envMarkers = Self.parseEnvMarkers(request.headers["x-neko-env-markers"])
            let hookPID = request.headers["x-neko-hook-pid"]
                .flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let effectiveBody: Data
            if request.body.isEmpty,
               let rawHeaderEvent = request.headers["x-neko-event"]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawHeaderEvent.isEmpty,
               rawHeaderEvent.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }) {
                // WHY-NOT: 空 body 补壳必须用通用键 "event"，不能用驼峰 "hookEventName"，否则会被误归类为 Antigravity 事件。
                effectiveBody = Data("{\"event\":\"\(rawHeaderEvent)\"}".utf8)
            } else {
                effectiveBody = request.body
            }
            let rawEvent = try PetEvent.decode(
                from: effectiveBody,
                sourceApp: sourceApp,
                isSubagentHint: headerSubagent
            )

            // 在回 200 OK 前完成 Layer 1（跨工具环境变量）与 Layer 2（Darwin 进程树快照）判定：
            // 此时 Hook 仍同步阻塞在 curl 上，调用方 CLI 进程 100% 存活、杜绝短命 -p 退出竞态或 PID 复用；
            // 长期进程通过 (pid, startTime) 缓存命中 <0.02ms，零 KERN_PROCARGS2 开销。
            let preAckSilenceReason: PetSilenceReason?
            if rawEvent.isSubagent || forceNotify {
                preAckSilenceReason = nil
            } else if let envReason = Self.resolveEnvSilence(
                agent: rawEvent.agent,
                transcriptPath: rawEvent.transcriptPath,
                envMarkers: envMarkers
            ) {
                preAckSilenceReason = envReason
            } else if let hookPID, hookPID > 1 {
                preAckSilenceReason = processAncestryDetector.evaluate(hookPID: hookPID)
            } else {
                preAckSilenceReason = nil
            }

            // 先毫秒级返回 200 OK，再在串行 postAckQueue 完成首行 transcript 判定并保序派发，绝不阻塞 Hook 也不乱序
            sendHTTPResponse(fd: fd, status: "200 OK", body: #"{"ok":true}"#)
            let detector = subagentDetector
            let handler = onEvent
            let targetQueue = dispatchQueue
            postAckQueue.async {
                let resolvedSubagent = detector.resolveIsSubagent(
                    conversationId: rawEvent.conversationId,
                    transcriptPath: rawEvent.transcriptPath,
                    explicitHint: rawEvent.isSubagent
                )
                var finalEvent = resolvedSubagent == rawEvent.isSubagent
                    ? rawEvent
                    : rawEvent.withSubagent(resolvedSubagent)
                if !resolvedSubagent, let silenceReason = preAckSilenceReason {
                    finalEvent = finalEvent.withSilenceReason(silenceReason)
                }
                if finalEvent.kind == .stop, finalEvent.reply == nil, finalEvent.agent == .antigravity,
                   !resolvedSubagent, finalEvent.silenceReason == nil, let path = finalEvent.transcriptPath {
                    finalEvent.reply = AntigravityReplyReader.lastReply(atPath: path)
                }
                let event = finalEvent
                targetQueue.async {
                    handler(event)
                }
            }
        } catch {
            let code = (error as? PetEventParseError)?.auditCode ?? "decode_error"
            sendHTTPResponse(fd: fd, status: "400 Bad Request", body: Self.makeErrorJSON(error.localizedDescription))
            notifyReject(code: code)
        }
    }

    /// 限频回调脱敏 400 错误码（仅在 ioQueue 调用，串行切至 dispatchQueue 防日志轮转竞态，且 1 秒限频防刷爆日志）
    private func notifyReject(code: String) {
        guard let handler = onReject else { return }
        let nowNs = DispatchTime.now().uptimeNanoseconds
        if lastRejectNotifyUptimeNs != 0, nowNs &- lastRejectNotifyUptimeNs < 1_000_000_000 {
            return
        }
        lastRejectNotifyUptimeNs = nowNs
        dispatchQueue.async {
            handler(code)
        }
    }

    private static func makeErrorJSON(_ message: String) -> String {
        let obj: [String: Any] = ["ok": false, "error": message]
        guard let data = try? JSONSerialization.data(withJSONObject: obj),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"ok":false,"error":"decode_failed"}"#
        }
        return text
    }

    static func parseEnvMarkers(_ raw: String?) -> Set<String> {
        guard let raw, !raw.isEmpty else { return [] }
        return Set(
            raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
    }

    /// 跨工具环境变量互认：严格要求 agent 已精确识别，绝不对 agent == nil 盲判（防空 body 补壳误杀 Antigravity 自身）
    static func resolveEnvSilence(
        agent: AgentKind?,
        transcriptPath: String?,
        envMarkers: Set<String>
    ) -> PetSilenceReason? {
        guard !envMarkers.isEmpty else { return nil }
        if agent == .antigravity {
            return envMarkers.contains("claude") ? .envNested : nil
        }
        if let agent, agent != .antigravity {
            return envMarkers.contains("agy_agent") ? .envNested : nil
        }
        // Gemini CLI 在 AgentKind.detect 返回 nil，仅凭其 /.gemini/ 非 antigravity 转录路径放行跨工具静默
        if let path = transcriptPath,
           path.contains("/.gemini/"),
           !path.contains("/.gemini/antigravity") {
            return envMarkers.contains("agy_agent") ? .envNested : nil
        }
        return nil
    }

    private struct HTTPRequest {
        let method: String
        let path: String
        let headers: [String: String]
        let body: Data
    }

    private enum ReadRequestResult {
        case ok(HTTPRequest)
        case emptyEOF
        case rejected(String)
    }

    private func readHTTPRequest(from fd: Int32) -> ReadRequestResult {
        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 8192)
        let separator = Data("\r\n\r\n".utf8)
        var headerEndRange: Range<Data.Index>?
        var contentLength: Int = 0
        var handledContinue = false
        let deadlineNs = DispatchTime.now().uptimeNanoseconds &+ UInt64(requestReadTimeoutMs) * 1_000_000

        while buffer.count < maxRequestBytes {
            if let range = headerEndRange {
                let bodyLength = buffer.count - range.upperBound
                if bodyLength >= contentLength {
                    break
                }
            }

            let nowNs = DispatchTime.now().uptimeNanoseconds
            if nowNs >= deadlineNs {
                return buffer.isEmpty ? .emptyEOF : .rejected("read_timeout")
            }
            let remainMs = Int32(max(1, min(Int64(Int32.max), Int64((deadlineNs - nowNs) / 1_000_000))))
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let pollRes = Darwin.poll(&pfd, 1, remainMs)
            if pollRes == 0 {
                return buffer.isEmpty ? .emptyEOF : .rejected("read_timeout")
            } else if pollRes < 0 {
                if errno == EINTR { continue }
                break
            }

            let maxToRead = min(chunk.count, maxRequestBytes - buffer.count)
            let readCount = Darwin.read(fd, &chunk, maxToRead)
            if readCount > 0 {
                buffer.append(chunk, count: readCount)
            } else if readCount == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                break
            }

            if headerEndRange == nil, let range = buffer.range(of: separator) {
                headerEndRange = range
                guard let headerMeta = parseHeaders(buffer.subdata(in: 0..<range.lowerBound)) else {
                    return .rejected("invalid_http")
                }
                contentLength = headerMeta.contentLength
                if contentLength > maxRequestBytes - range.upperBound {
                    return .rejected("payload_too_large")
                }
                // 兼容 curl 发送 Expect: 100-continue，立即回应避免客户端干等 1 秒
                if !handledContinue, headerMeta.expectContinue {
                    handledContinue = true
                    writeAll(fd: fd, data: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
                }
            }
        }

        if buffer.isEmpty {
            return .emptyEOF
        }
        guard let range = headerEndRange,
              let headerMeta = parseHeaders(buffer.subdata(in: 0..<range.lowerBound)) else {
            return buffer.count >= maxRequestBytes ? .rejected("payload_too_large") : .rejected("invalid_http")
        }

        let bodyStart = range.upperBound
        let availableBody = buffer.count - bodyStart
        guard availableBody >= headerMeta.contentLength else {
            return .rejected("incomplete_body")
        }

        let bodySlice: Data
        if headerMeta.contentLength > 0 {
            bodySlice = buffer.subdata(in: bodyStart..<(bodyStart + headerMeta.contentLength))
        } else {
            bodySlice = Data()
        }

        return .ok(HTTPRequest(
            method: headerMeta.method,
            path: headerMeta.path,
            headers: headerMeta.headers,
            body: bodySlice
        ))
    }

    private struct ParsedHeaderMeta {
        let method: String
        let path: String
        let headers: [String: String]
        let contentLength: Int
        let expectContinue: Bool
    }

    private func parseHeaders(_ data: Data) -> ParsedHeaderMeta? {
        guard let text = String(data: data, encoding: .utf8) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }

        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0]).uppercased()
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let key = line[..<colonIndex].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colonIndex)...].trimmingCharacters(in: .whitespaces)
            headers[key] = value
        }

        let contentLength = headers["content-length"].flatMap(Int.init) ?? 0
        guard contentLength >= 0 else { return nil }
        let expectContinue = headers["expect"]?.lowercased().contains("100-continue") == true

        return ParsedHeaderMeta(
            method: method,
            path: path,
            headers: headers,
            contentLength: contentLength,
            expectContinue: expectContinue
        )
    }

    private func sendHTTPResponse(fd: Int32, status: String, body: String) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var response = Data(header.utf8)
        response.append(bodyData)
        writeAll(fd: fd, data: response)
    }

    private func writeAll(fd: Int32, data: Data) {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            var totalSent = 0
            while totalSent < data.count {
                let written = Darwin.write(fd, base.advanced(by: totalSent), data.count - totalSent)
                if written > 0 {
                    totalSent += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
    }
}

/// 轻量同步 AF_UNIX 客户端（供二次启动单实例冲突时短超时唤醒已在运行的桌宠实例）
public enum UnixSocketClient {
    /// 向运行中的桌宠 Socket 发送 `{"event":"wake"}`；失败或超时返回 false，绝不长时间阻塞重复启动退出
    @discardableResult
    public static func sendWake(
        socketPath: String = NekoIPCDefaults.socketPath,
        timeoutMs: Int = 350
    ) -> Bool {
        sendEvent(socketPath: socketPath, payloadJSON: #"{"event":"wake"}"#, timeoutMs: timeoutMs)
    }

    @discardableResult
    public static func sendEvent(
        socketPath: String,
        payloadJSON: String,
        timeoutMs: Int = 350
    ) -> Bool {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { Darwin.close(fd) }

        _ = Darwin.fcntl(fd, F_SETFD, FD_CLOEXEC)

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        let clampedMs = max(50, min(timeoutMs, 3000))
        var timeout = timeval(
            tv_sec: clampedMs / 1000,
            tv_usec: __darwin_suseconds_t((clampedMs % 1000) * 1000)
        )
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard pathBytes.count <= maxLen else { return false }

        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuffer in
            rawBuffer.initializeMemory(as: UInt8.self, repeating: 0)
            for (index, byte) in pathBytes.enumerated() {
                rawBuffer[index] = byte
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, addrLen)
            }
        }
        guard connected == 0 else { return false }

        let bodyData = Data(payloadJSON.utf8)
        let request = "POST /event HTTP/1.1\r\nHost: localhost\r\nContent-Type: application/json\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(request.utf8)
        payload.append(bodyData)

        var sent = 0
        let sendOK: Bool = payload.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return false }
            while sent < payload.count {
                let n = Darwin.write(fd, base.advanced(by: sent), payload.count - sent)
                if n > 0 {
                    sent += n
                } else if n < 0 && errno == EINTR {
                    continue
                } else {
                    return false
                }
            }
            return true
        }
        guard sendOK else { return false }

        var responseBuf = [UInt8](repeating: 0, count: 512)
        let readCount = Darwin.read(fd, &responseBuf, responseBuf.count)
        guard readCount > 0 else { return false }
        let responseText = String(decoding: responseBuf[0..<readCount], as: UTF8.self)
        return responseText.contains("200 OK")
    }
}

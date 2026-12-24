import Darwin
import Foundation

/// Antigravity 子智能体会话识别器（只读常规文件首行 ≤64KB + conversationId 内存缓存，严禁在主线程或同步 Hook 路径阻塞）
public final class SubagentTranscriptDetector: @unchecked Sendable {
    private static let maxHeaderBytes = 64 * 1024
    private static let maxCacheEntries = 512

    private let lock = NSLock()
    private var cache: [String: Bool] = [:]
    private var insertionOrder: [String] = []

    public init() {}

    /// 结合环境变量提示与 transcriptPath 首行判定当前会话是否为 Antigravity 子智能体
    /// 约束：严格正向匹配 `(step_index == 0 && type == "SYSTEM_MESSAGE")`（100% 覆盖 SYSTEM 与 SYSTEM_SDK，绝不误杀 Claude Code）；
    /// 缺省哨兵 ID `"default"` 严禁读写缓存以防跨会话污染；文件未落盘或解析异常时 fail-open 返回 false 且不缓存，待后续事件补检。
    public func resolveIsSubagent(
        conversationId: String,
        transcriptPath: String?,
        explicitHint: Bool
    ) -> Bool {
        let canCache = !conversationId.isEmpty && conversationId != "default"

        if explicitHint {
            if canCache {
                storeCache(conversationId: conversationId, isSubagent: true)
            }
            return true
        }

        if canCache, let cached = readCache(conversationId: conversationId) {
            return cached
        }

        guard let path = transcriptPath?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return false
        }

        guard let inspected = Self.inspectTranscriptFirstLine(atPath: path) else {
            return false
        }

        if canCache {
            storeCache(conversationId: conversationId, isSubagent: inspected)
        }
        return inspected
    }

    /// 只读取常规 transcript 文件前 64KB 首行并判断是否为 Antigravity 子智能体
    /// 返回 nil 表示非常规文件、不可读、为空或首行尚未写完整（调用方应 fail-open 且不缓存）
    public static func inspectTranscriptFirstLine(atPath path: String) -> Bool? {
        // WHY-NOT: 使用 O_RDONLY | O_NONBLOCK 打开再 fstat 校验常规文件 (S_IFREG)，
        // 既避免 TOCTOU 竞态，又防止恶意或异常 FIFO/管道/设备文件阻塞 postAckQueue。
        let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
            Darwin.close(fd)
            return nil
        }

        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }

        let headData: Data
        do {
            headData = try handle.read(upToCount: maxHeaderBytes) ?? Data()
        } catch {
            return nil
        }
        guard !headData.isEmpty else { return nil }

        let newlineByte = UInt8(ascii: "\n")
        let lineData: Data
        if let nlIndex = headData.firstIndex(of: newlineByte) {
            lineData = headData[headData.startIndex..<nlIndex]
        } else if headData.count < maxHeaderBytes {
            lineData = headData
        } else {
            // 首行超过 64KB 且未见换行，避免整文件扫描，直接 fail-open
            return nil
        }

        guard !lineData.isEmpty,
              let raw = try? JSONSerialization.jsonObject(with: lineData, options: []),
              let dict = raw as? [String: Any] else {
            return nil
        }

        // WHY-NOT: 必须正向严格匹配 Antigravity 的 (step_index == 0 && type == "SYSTEM_MESSAGE")，
        // 既同时覆盖 source=="SYSTEM" 与 source=="SYSTEM_SDK"（实测占子智能体 18.2%），
        // 又避免反向条件误杀 Claude Code transcript 首行常见的 file-history-snapshot / summary。
        guard let stepIndex = dict["step_index"] as? Int,
              let stepType = dict["type"] as? String else {
            return false
        }
        return stepIndex == 0 && stepType == "SYSTEM_MESSAGE"
    }

    private func readCache(conversationId: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        return cache[conversationId]
    }

    private func storeCache(conversationId: String, isSubagent: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if cache[conversationId] != nil {
            cache[conversationId] = isSubagent
            return
        }
        if cache.count >= Self.maxCacheEntries {
            let evictCount = insertionOrder.count / 2
            if evictCount > 0 {
                for evicted in insertionOrder.prefix(evictCount) {
                    cache.removeValue(forKey: evicted)
                }
                insertionOrder.removeFirst(evictCount)
            }
        }
        cache[conversationId] = isSubagent
        insertionOrder.append(conversationId)
    }
}

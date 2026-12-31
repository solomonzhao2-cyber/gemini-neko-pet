import Darwin
import Foundation
import NekoCore

/// 识别出的 AI CLI / 后台执行器类型（不包含 GUI 宿主或终端容器，避免内置终端交互聊天误杀）
public enum AIExecutorKind: String, Sendable, Equatable {
    case antigravityCLI
    case antigravityLS
    case claudeCode
    case codex
    case geminiCLI

    /// 折叠相邻包装壳时使用的同源家族（例如 node codex.js -> codex-*，或未来的 agy -> language_server）
    var toolFamily: String {
        switch self {
        case .antigravityCLI, .antigravityLS: return "antigravity"
        case .claudeCode: return "claudeCode"
        case .codex: return "codex"
        case .geminiCLI: return "geminiCLI"
        }
    }
}

/// 进程身份键（PID + 内核记录的启动时间戳），防止 PID 复用且按进程生命周期复用缓存
public struct ProcessIdentity: Hashable, Sendable {
    public let pid: Int32
    public let startTimeSec: UInt64
    public let startTimeUsec: UInt64

    public init(pid: Int32, startTimeSec: UInt64, startTimeUsec: UInt64) {
        self.pid = pid
        self.startTimeSec = startTimeSec
        self.startTimeUsec = startTimeUsec
    }
}

/// 解析后的安全参数记号（严禁拷贝超长 prompt 正文或 envp）
public enum SafeArgToken: Sendable, Equatable {
    case empty
    case doubleDash
    case flag(String)
    case flagWithValue(String, String?)
    case word(String)
    case opaqueValue
}

/// 单个进程的最小只读元数据快照
public struct ProcessNodeSnapshot: Sendable, Equatable {
    public let identity: ProcessIdentity
    public let ppid: Int32
    public let executablePath: String
    public let argv0Base: String?
    public let tokens: [SafeArgToken]

    public init(
        identity: ProcessIdentity,
        ppid: Int32,
        executablePath: String,
        argv0Base: String? = nil,
        tokens: [SafeArgToken] = []
    ) {
        self.identity = identity
        self.ppid = ppid
        self.executablePath = executablePath
        self.argv0Base = argv0Base
        self.tokens = tokens
    }
}

/// 进程元数据查询接口（生产使用 Darwin 内核只读 API，单测可注入假进程表隔离宿主环境）
public protocol ProcessInspecting: Sendable {
    func basicInfo(pid: Int32) -> (identity: ProcessIdentity, ppid: Int32, executablePath: String)?
    func parsedArgs(pid: Int32) -> (argv0Base: String?, tokens: [SafeArgToken])?
}

/// macOS 无特权原生进程探测器（仅查当前 UID 进程，零子进程 fork）
public struct DarwinProcessInspector: ProcessInspecting {
    /// 与 macOS `kern.argmax` 对齐（1 MiB），避免过大分配
    public static let maxProcArgsBytes = 1_048_576
    private static let maxArgCount: Int32 = 4096
    private static let maxFlagNameBytes = 48
    private static let maxShortWordBytes = 256

    /// 仅对短枚举值选项保留 `=` 后面的短值，绝不拷贝 `--print=<prompt>` 等正文值
    private static let valueCapturedEqualFlags: Set<String> = [
        "--input-format",
        "--output-format",
        "--permission-prompt-tool",
        "--permission-prompts"
    ]

    public init() {}

    public func basicInfo(pid: Int32) -> (identity: ProcessIdentity, ppid: Int32, executablePath: String)? {
        guard pid > 1 else { return nil }
        var bsd = proc_bsdinfo()
        let expected = Int32(MemoryLayout<proc_bsdinfo>.size)
        let got = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bsd, expected)
        guard got == expected else { return nil }
        // 仅访问当前用户的进程，遵守最小权限边界
        guard bsd.pbi_uid == getuid() else { return nil }

        var pathBuf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let pathLen = proc_pidpath(pid, &pathBuf, UInt32(pathBuf.count))
        let execPath: String
        if pathLen > 0 {
            let bytes = pathBuf.prefix(Int(pathLen)).map { UInt8(bitPattern: $0) }
            execPath = String(decoding: bytes, as: UTF8.self)
        } else {
            execPath = ""
        }

        let identity = ProcessIdentity(
            pid: pid,
            startTimeSec: bsd.pbi_start_tvsec,
            startTimeUsec: bsd.pbi_start_tvusec
        )
        return (identity: identity, ppid: Int32(bsd.pbi_ppid), executablePath: execPath)
    }

    public func parsedArgs(pid: Int32) -> (argv0Base: String?, tokens: [SafeArgToken])? {
        guard pid > 1 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]

        // 先查真实大小，遇 ENOMEM 最多重试一次；解析完立即清零临时缓冲以缩短内核 envp 在堆内驻留
        for _ in 0..<2 {
            var neededSize: Int = 0
            guard sysctl(&mib, 3, nil, &neededSize, nil, 0) == 0, neededSize >= MemoryLayout<Int32>.size else {
                return nil
            }
            var allocSize = min(neededSize, Self.maxProcArgsBytes)
            var buffer = [UInt8](repeating: 0, count: allocSize)
            let result = sysctl(&mib, 3, &buffer, &allocSize, nil, 0)
            if result == 0 {
                let parsed = Self.parseProcArgs2Buffer(buffer.prefix(allocSize))
                Self.zeroMemory(&buffer)
                return parsed
            }
            let err = errno
            Self.zeroMemory(&buffer)
            if err != ENOMEM {
                return nil
            }
        }
        return nil
    }

    /// 严格解析 macOS `KERN_PROCARGS2` 原始字节流：
    /// `[int32 argc][exec_path\0][对齐 \0 填充][argv[0]\0]...[argv[argc-1]\0][envp...]`
    /// WHY-NOT: 严禁使用 `split(separator: 0)`（默认跳过空段），否则 `--tools ""` 这类空参数会让计数少算、
    /// 越界读入紧随其后的 `envp[]` 触发凭证泄露风险；必须严格按单个 `\0` 步进并在 `argc` 处硬停止。
    public static func parseProcArgs2Buffer<C: RandomAccessCollection>(
        _ raw: C
    ) -> (argv0Base: String?, tokens: [SafeArgToken])? where C.Element == UInt8, C.Index == Int {
        let count = raw.count
        let startIdx = raw.startIndex
        let endIdx = raw.endIndex
        guard count >= MemoryLayout<Int32>.size else { return nil }

        let argc: Int32 = raw.withContiguousStorageIfAvailable { ptr -> Int32 in
            UnsafeRawBufferPointer(ptr).loadUnaligned(as: Int32.self)
        } ?? {
            let b0 = UInt32(raw[startIdx])
            let b1 = UInt32(raw[startIdx + 1]) << 8
            let b2 = UInt32(raw[startIdx + 2]) << 16
            let b3 = UInt32(raw[startIdx + 3]) << 24
            return Int32(bitPattern: b0 | b1 | b2 | b3)
        }()

        guard argc > 0, argc <= maxArgCount else { return nil }

        var cursor = startIdx + MemoryLayout<Int32>.size
        // 1) 跳过 exec_path（以 \0 结束）
        while cursor < endIdx && raw[cursor] != 0 {
            cursor += 1
        }
        // 2) 跳过 exec_path 后的对齐 \0 填充，定位到 argv[0] 起点
        while cursor < endIdx && raw[cursor] == 0 {
            cursor += 1
        }
        guard cursor < endIdx else { return nil }

        var argv0Base: String?
        var tokens: [SafeArgToken] = []
        tokens.reserveCapacity(min(Int(argc), 32))

        for argIndex in 0..<Int(argc) {
            if cursor >= endIdx {
                break
            }
            let argStart = cursor
            while cursor < endIdx && raw[cursor] != 0 {
                cursor += 1
            }
            let slice = raw[argStart..<cursor]
            // 严格步进单个 \0，保留空参数（如 --tools ""），绝不吞掉连续 \0
            if cursor < endIdx {
                cursor += 1
            }

            if argIndex == 0 {
                argv0Base = extractPathBasename(from: slice)
                continue
            }

            tokens.append(classifyArgBytes(slice))
        }

        return (argv0Base: argv0Base, tokens: tokens)
    }

    private static func extractPathBasename<C: RandomAccessCollection>(
        from bytes: C
    ) -> String? where C.Element == UInt8, C.Index == Int {
        guard !bytes.isEmpty else { return nil }
        let slash = UInt8(ascii: "/")
        var segStart = bytes.startIndex
        var idx = bytes.startIndex
        while idx < bytes.endIndex {
            if bytes[idx] == slash {
                segStart = idx + 1
            }
            idx += 1
        }
        guard segStart < bytes.endIndex else { return nil }
        let tail = bytes[segStart..<min(bytes.endIndex, segStart + maxShortWordBytes)]
        let base = String(decoding: tail, as: UTF8.self)
        return base.isEmpty ? nil : base
    }

    private static func classifyArgBytes<C: RandomAccessCollection>(
        _ slice: C
    ) -> SafeArgToken where C.Element == UInt8, C.Index == Int {
        guard !slice.isEmpty else { return .empty }
        let dash = UInt8(ascii: "-")
        let eq = UInt8(ascii: "=")
        let lf = UInt8(ascii: "\n")
        let cr = UInt8(ascii: "\r")

        if slice[slice.startIndex] == dash {
            if slice.count == 2 && slice[slice.startIndex + 1] == dash {
                return .doubleDash
            }
            if let eqIndex = slice.firstIndex(of: eq) {
                let keySlice = slice[slice.startIndex..<min(eqIndex, slice.startIndex + maxFlagNameBytes)]
                let key = String(decoding: keySlice, as: UTF8.self)
                if valueCapturedEqualFlags.contains(key) {
                    let valStart = eqIndex + 1
                    let valEnd = min(slice.endIndex, valStart + 32)
                    if valStart < valEnd {
                        let valSlice = slice[valStart..<valEnd]
                        if !valSlice.contains(lf) && !valSlice.contains(cr) {
                            return .flagWithValue(key, String(decoding: valSlice, as: UTF8.self))
                        }
                    }
                    return .flagWithValue(key, "")
                }
                // 其余带 = 的参数（特别是 --print=<大段 prompt>）绝不拷贝值
                return .flagWithValue(key, nil)
            }
            let keySlice = slice[slice.startIndex..<min(slice.endIndex, slice.startIndex + maxFlagNameBytes)]
            return .flag(String(decoding: keySlice, as: UTF8.self))
        }

        if slice.count > maxShortWordBytes || slice.contains(lf) || slice.contains(cr) {
            return .opaqueValue
        }
        return .word(String(decoding: slice, as: UTF8.self))
    }

    private static func zeroMemory(_ buffer: inout [UInt8]) {
        guard !buffer.isEmpty else { return }
        buffer.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            _ = Darwin.memset_s(base, raw.count, 0, raw.count)
        }
    }
}

/// 跨工具嵌套与无头 CLI 模式探测器（独立于 SubagentTranscriptDetector，按进程身份缓存）
public final class ProcessAncestryDetector: @unchecked Sendable {
    public static let maxAncestryHops = 32
    private static let maxShellWrapperHops = 2
    private static let maxCacheEntries = 256

    private static let shellNames: Set<String> = ["sh", "bash", "zsh", "dash"]
    private static let jsInterpreterNames: Set<String> = ["node", "bun", "deno"]

    private static let claudeValueFlags: Set<String> = [
        "-m", "--model", "-n", "--name", "--tools", "--effort", "--agent",
        "--system-prompt", "--append-system-prompt", "--settings", "--setting-sources",
        "--input-format", "--output-format", "--permission-prompt-tool", "--permission-prompts",
        "--permission-mode", "--session-id", "--resume", "-r", "--add-dir",
        "--plugin-dir", "--plugin-url", "--debug-file", "--json-schema", "--fallback-model",
        "--max-budget-usd", "--mcp-config", "--allowedtools", "--disallowedtools",
        "--allowed-tools", "--disallowed-tools"
    ]
    private static let claudeBooleanClusterChars: Set<Character> = ["c", "v", "d", "p"]

    private static let agyValueFlags: Set<String> = [
        "--model", "--mode", "--effort", "--agent", "--add-dir", "--conversation", "-r", "--resume",
        "--settings", "--input-format", "--output-format", "--json-schema", "--print-timeout",
        "--project", "--log-file", "--hub-port"
    ]

    private static let codexValueFlags: Set<String> = [
        "-m", "--model", "-C", "--cd", "-p", "--profile", "-c", "--config",
        "-s", "--sandbox", "-a", "--ask-for-approval", "--add-dir", "-i", "--image",
        "--local-provider", "--output-schema", "-o", "--output-last-message"
    ]

    private let inspector: any ProcessInspecting
    private let lock = NSLock()
    private var cache: [ProcessIdentity: PetSilenceReason?] = [:]
    private var insertionOrder: [ProcessIdentity] = []

    public init(inspector: any ProcessInspecting = DarwinProcessInspector()) {
        self.inspector = inspector
    }

    /// 根据 dispatch.sh 上报的自身 PID 评估是否为跨工具嵌套或无头脚本调用（带进程级缓存）
    public func evaluate(hookPID: Int32) -> PetSilenceReason? {
        guard hookPID > 1 else { return nil }
        guard let hookInfo = inspector.basicInfo(pid: hookPID), hookInfo.ppid > 1 else {
            return nil
        }

        // 跳过 Hook 自身外层的 1~2 层瞬态 sh/bash/zsh 包装壳，把缓存锚定在长生命周期调用者（如 claude/agy/language_server）
        var anchorPID = hookInfo.ppid
        var anchorBasic: (identity: ProcessIdentity, ppid: Int32, executablePath: String)?
        var skippedShells = 0
        var visited: Set<Int32> = [hookPID]

        while anchorPID > 1 && !visited.contains(anchorPID) {
            visited.insert(anchorPID)
            guard let info = inspector.basicInfo(pid: anchorPID) else { return nil }
            let base = Self.pathBasename(info.executablePath).lowercased()
            if Self.shellNames.contains(base) && skippedShells < Self.maxShellWrapperHops && info.ppid > 1 {
                skippedShells += 1
                anchorPID = info.ppid
                anchorBasic = info
                continue
            }
            anchorBasic = info
            break
        }

        guard let anchor = anchorBasic else { return nil }
        if let cached = readCache(for: anchor.identity) {
            return cached
        }

        // 按需回溯最多 32 跳祖先链，仅对候选 AI 执行器与 JS 解释器调用 KERN_PROCARGS2
        var chain: [ProcessNodeSnapshot] = []
        chain.reserveCapacity(8)
        var currentInfo: (identity: ProcessIdentity, ppid: Int32, executablePath: String)? = anchor
        var seenWalk: Set<Int32> = [hookPID]

        while let info = currentInfo, chain.count < Self.maxAncestryHops {
            let pid = info.identity.pid
            if seenWalk.contains(pid) { break }
            seenWalk.insert(pid)

            let needArgs = Self.shouldReadArgs(executablePath: info.executablePath)
            let parsed = needArgs ? inspector.parsedArgs(pid: pid) : nil
            chain.append(ProcessNodeSnapshot(
                identity: info.identity,
                ppid: info.ppid,
                executablePath: info.executablePath,
                argv0Base: parsed?.argv0Base,
                tokens: parsed?.tokens ?? []
            ))

            if info.ppid <= 1 { break }
            currentInfo = inspector.basicInfo(pid: info.ppid)
        }

        let decision = Self.classifyAncestry(chain)
        storeCache(identity: anchor.identity, reason: decision)
        return decision
    }

    /// 纯函数分类器（便于单元测试直接喂入虚拟祖先链，从最近调用者到最远祖先排序）
    public static func classifyAncestry(_ chain: [ProcessNodeSnapshot]) -> PetSilenceReason? {
        guard !chain.isEmpty else { return nil }

        struct MatchedExecutor {
            let chainIndex: Int
            let kind: AIExecutorKind
            let effectiveTokens: [SafeArgToken]
        }

        var matched: [MatchedExecutor] = []
        for (idx, node) in chain.enumerated() {
            if let (kind, effectiveTokens) = identifyExecutor(node) {
                matched.append(MatchedExecutor(chainIndex: idx, kind: kind, effectiveTokens: effectiveTokens))
            }
        }
        guard !matched.isEmpty else { return nil }

        // 规则 B：折叠紧邻（相距 1 跳）的同源包装壳（如 node codex.js -> codex-* 或 sh -> claude.exe）后，
        // 若仍存在 ≥2 个 AI 执行器，即判定为跨工具/跨进程嵌套调用
        var folded: [MatchedExecutor] = []
        for item in matched {
            if let prev = folded.last,
               item.chainIndex - prev.chainIndex == 1,
               item.kind.toolFamily == prev.kind.toolFamily {
                // 保留更贴近真实入口或带有效参数的一侧（通常后者/wrapper 与前者等价，保留离 Hook 最近的节点供规则 A 检视）
                continue
            }
            folded.append(item)
        }
        if folded.count >= 2 {
            return .procNested
        }

        // 规则 A：检视当前折叠后的单次调用链中是否处于无头非交互打印模式（覆盖 wrapper 与真实二进制参数分离场景）
        if matched.contains(where: { isHeadlessInvocation(kind: $0.kind, tokens: $0.effectiveTokens) }) {
            return .procHeadless
        }

        return nil
    }

    /// 识别单个进程是否为受关注的 AI 执行器，并剥离解释器前置脚本路径返回真正传给该 CLI 的参数列表
    public static func identifyExecutor(_ node: ProcessNodeSnapshot) -> (AIExecutorKind, [SafeArgToken])? {
        let fullLower = node.executablePath.lowercased()
        let exactBase = pathBasename(node.executablePath)
        let argv0Exact = node.argv0Base ?? ""

        // WHY-NOT: macOS 桌面 GUI 宿主（如 /Applications/Claude.app/Contents/MacOS/Claude、Codex.app/Contents/MacOS/Codex）
        // 的可执行文件名首字母大写；绝不可盲目 lowercased() 把 GUI 宿主误认成 CLI 执行器，否则 Claude/Codex 桌面版正常对话
        // （Claude -> disclaimer -> claude）或内置终端手工聊天（Claude -> Helper -> bash -> claude）会被误判成双层嵌套。
        if isDesktopGUIHostBinary(path: node.executablePath, exactBase: exactBase) {
            return nil
        }

        // 1) Antigravity CLI (`agy`)
        if exactBase == "agy" || argv0Exact == "agy" {
            return (.antigravityCLI, node.tokens)
        }

        // 2) Antigravity Language Server（限定路径含 antigravity，防误撞其他无关 LSP 进程）
        if exactBase.hasPrefix("language_server") && fullLower.contains("antigravity") {
            return (.antigravityLS, node.tokens)
        }

        // 3) Claude Code 原生 / npm 软链 / 官方 versions/<semver> / Claude 桌面版内置 engine 安装形态
        if exactBase == "claude" || exactBase == "claude.exe"
            || argv0Exact == "claude" || argv0Exact == "claude.exe"
            || fullLower.contains("/.local/share/claude/versions/")
            || fullLower.contains("/claude-code/")
            || fullLower.contains("/@anthropic-ai/claude-code/") {
            return (.claudeCode, node.tokens)
        }

        // 4) Codex 原生二进制（codex 或 codex-aarch64-apple-darwin 等平台后缀）
        if exactBase == "codex" || argv0Exact == "codex"
            || (exactBase.hasPrefix("codex-") && fullLower.contains("codex")) {
            return (.codex, node.tokens)
        }

        // 5) Gemini CLI 直跑
        if exactBase == "gemini" || argv0Exact == "gemini" {
            return (.geminiCLI, node.tokens)
        }

        // 6) JS 解释器包装形态（node / bun / deno 执行 gemini.js / codex.js / @anthropic-ai/claude-code）
        let lowerBase = exactBase.lowercased()
        let argv0Lower = argv0Exact.lowercased()
        if jsInterpreterNames.contains(lowerBase) || jsInterpreterNames.contains(argv0Lower) {
            if let (scriptPath, restTokens) = extractInterpreterScript(from: node.tokens) {
                let scriptLower = scriptPath.lowercased()
                let scriptBase = pathBasename(scriptLower)
                if scriptLower.contains("/@anthropic-ai/claude-code/") || scriptBase == "claude.js" || scriptBase == "claude.mjs" {
                    return (.claudeCode, restTokens)
                }
                if scriptLower.contains("/@openai/codex/") || scriptBase == "codex.js" || scriptBase == "codex.mjs" {
                    return (.codex, restTokens)
                }
                if scriptLower.contains("/@google/gemini-cli/") || scriptBase == "gemini.js" || scriptBase == "gemini.mjs" {
                    return (.geminiCLI, restTokens)
                }
            }
        }

        return nil
    }

    private static func isDesktopGUIHostBinary(path: String, exactBase: String) -> Bool {
        guard let first = exactBase.unicodeScalars.first, first.value >= 65 && first.value <= 90 else {
            return false
        }
        return path.contains(".app/Contents/MacOS/")
    }

    /// 规则 A 状态机：精准识别无头打印模式并豁免 IDE 双向流式交互插件
    public static func isHeadlessInvocation(kind: AIExecutorKind, tokens: [SafeArgToken]) -> Bool {
        switch kind {
        case .antigravityLS:
            return false
        case .antigravityCLI:
            return scanPrintMode(tokens: tokens, valueFlags: agyValueFlags, allowClusterShortP: false)
        case .claudeCode:
            return scanPrintMode(tokens: tokens, valueFlags: claudeValueFlags, allowClusterShortP: true)
        case .geminiCLI:
            return scanGeminiPrintMode(tokens: tokens)
        case .codex:
            return scanCodexExec(tokens: tokens)
        }
    }

    private static func scanPrintMode(
        tokens: [SafeArgToken],
        valueFlags: Set<String>,
        allowClusterShortP: Bool
    ) -> Bool {
        var hasPrint = false
        var hasStreamJsonInput = false
        var hasInteractivePermissionBridge = false
        var index = 0

        while index < tokens.count {
            let token = tokens[index]
            switch token {
            case .doubleDash:
                // `--` 之后皆为位置参数，立即终止选项扫描
                index = tokens.count
            case .flag(let key):
                if key == "-p" || key == "--print" || key == "--prompt" {
                    hasPrint = true
                } else if allowClusterShortP && isClaudeShortClusterWithP(key) {
                    hasPrint = true
                } else if key == "--permission-prompt-tool" || key == "--permission-prompts" {
                    hasInteractivePermissionBridge = true
                    index += 1
                } else if key == "--input-format" {
                    if index + 1 < tokens.count, case .word(let val) = tokens[index + 1], val.lowercased() == "stream-json" {
                        hasStreamJsonInput = true
                    }
                    index += 1
                } else if valueFlags.contains(key) {
                    index += 1
                }
            case .flagWithValue(let key, let shortVal):
                if key == "-p" || key == "--print" || key == "--prompt" {
                    hasPrint = true
                } else if key == "--permission-prompt-tool" || key == "--permission-prompts" {
                    hasInteractivePermissionBridge = true
                } else if key == "--input-format", shortVal?.lowercased() == "stream-json" {
                    hasStreamJsonInput = true
                }
            case .empty, .word, .opaqueValue:
                break
            }
            index += 1
        }

        guard hasPrint else { return false }
        // 豁免 VS Code / Cursor / JetBrains 等 IDE 侧边栏双向流式交互会话
        if hasStreamJsonInput && hasInteractivePermissionBridge {
            return false
        }
        return true
    }

    private static func scanGeminiPrintMode(tokens: [SafeArgToken]) -> Bool {
        var index = 0
        while index < tokens.count {
            switch tokens[index] {
            case .doubleDash:
                return false
            case .flag(let key):
                if key == "-p" || key == "--prompt" {
                    return true
                }
                if key == "-m" || key == "--model" || key == "-o" || key == "--output-format" {
                    index += 1
                }
            case .flagWithValue(let key, _):
                if key == "-p" || key == "--prompt" {
                    return true
                }
            case .empty, .word, .opaqueValue:
                break
            }
            index += 1
        }
        return false
    }

    private static func scanCodexExec(tokens: [SafeArgToken]) -> Bool {
        var index = 0
        while index < tokens.count {
            switch tokens[index] {
            case .doubleDash:
                return false
            case .flag(let key):
                if codexValueFlags.contains(key) {
                    index += 1
                }
            case .flagWithValue:
                break
            case .word(let word):
                // 首个非选项位置参数即为子命令
                return word == "exec"
            case .empty, .opaqueValue:
                return false
            }
            index += 1
        }
        return false
    }

    private static func isClaudeShortClusterWithP(_ flag: String) -> Bool {
        guard flag.hasPrefix("-"), !flag.hasPrefix("--"), flag.count >= 2 else { return false }
        let body = flag.dropFirst()
        guard body.contains("p") else { return false }
        return body.allSatisfy { claudeBooleanClusterChars.contains($0) }
    }

    /// 提取解释器（node/bun/deno）执行的脚本路径，跳过解释器自身前置选项
    private static func extractInterpreterScript(from tokens: [SafeArgToken]) -> (String, [SafeArgToken])? {
        var index = 0
        while index < tokens.count {
            switch tokens[index] {
            case .doubleDash:
                if index + 1 < tokens.count, case .word(let script) = tokens[index + 1] {
                    return (script, Array(tokens.dropFirst(index + 2)))
                }
                return nil
            case .flag(let key):
                // node 常见带值选项（-r/--require、--loader、-e/--eval 等）；遇 -e/-c 直接判定不是脚本文件
                if key == "-e" || key == "--eval" || key == "-p" || key == "--print" {
                    return nil
                }
                if key == "-r" || key == "--require" || key == "--loader" || key == "--import" || key == "--conditions" {
                    index += 1
                }
            case .flagWithValue:
                break
            case .word(let script):
                return (script, Array(tokens.dropFirst(index + 1)))
            case .empty, .opaqueValue:
                return nil
            }
            index += 1
        }
        return nil
    }

    /// 仅对可能为 AI 执行器或 JS 解释器的进程调用 `KERN_PROCARGS2`，避免读取无关进程及桌面 GUI 宿主的内核缓冲
    private static func shouldReadArgs(executablePath: String) -> Bool {
        let exactBase = pathBasename(executablePath)
        if exactBase.isEmpty { return true }
        if isDesktopGUIHostBinary(path: executablePath, exactBase: exactBase) {
            return false
        }
        if exactBase == "agy" || exactBase == "claude" || exactBase == "claude.exe" || exactBase == "codex" || exactBase == "gemini" {
            return true
        }
        if exactBase.hasPrefix("codex-") {
            return true
        }
        if jsInterpreterNames.contains(exactBase.lowercased()) {
            return true
        }
        let lower = executablePath.lowercased()
        if lower.contains("/.local/share/claude/versions/") || lower.contains("/claude-code/") || lower.contains("/@anthropic-ai/claude-code/") {
            return true
        }
        return false
    }

    private static func pathBasename(_ path: String) -> String {
        guard !path.isEmpty else { return "" }
        if let idx = path.lastIndex(of: "/") {
            return String(path[path.index(after: idx)...])
        }
        return path
    }

    private func readCache(for identity: ProcessIdentity) -> PetSilenceReason?? {
        lock.lock()
        defer { lock.unlock() }
        return cache[identity]
    }

    private func storeCache(identity: ProcessIdentity, reason: PetSilenceReason?) {
        lock.lock()
        defer { lock.unlock() }
        if cache[identity] != nil {
            cache[identity] = reason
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
        cache[identity] = reason
        insertionOrder.append(identity)
    }
}

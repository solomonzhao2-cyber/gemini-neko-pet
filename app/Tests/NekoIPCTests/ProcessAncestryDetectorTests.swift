import Foundation
import NekoCore
import Testing
@testable import NekoIPC

private final class FakeProcessInspector: ProcessInspecting, @unchecked Sendable {
    struct Entry: Sendable {
        let identity: ProcessIdentity
        let ppid: Int32
        let path: String
        let argv0Base: String?
        let tokens: [SafeArgToken]
    }

    private let lock = NSLock()
    private var entries: [Int32: Entry]
    private var _parsedArgsCalls: [Int32] = []

    init(_ list: [Entry]) {
        self.entries = Dictionary(uniqueKeysWithValues: list.map { ($0.identity.pid, $0) })
    }

    var parsedArgsCalls: [Int32] {
        lock.lock()
        defer { lock.unlock() }
        return _parsedArgsCalls
    }

    func update(_ entry: Entry) {
        lock.lock()
        entries[entry.identity.pid] = entry
        lock.unlock()
    }

    func basicInfo(pid: Int32) -> (identity: ProcessIdentity, ppid: Int32, executablePath: String)? {
        lock.lock()
        defer { lock.unlock() }
        guard let e = entries[pid] else { return nil }
        return (identity: e.identity, ppid: e.ppid, executablePath: e.path)
    }

    func parsedArgs(pid: Int32) -> (argv0Base: String?, tokens: [SafeArgToken])? {
        lock.lock()
        _parsedArgsCalls.append(pid)
        let e = entries[pid]
        lock.unlock()
        guard let e else { return nil }
        return (argv0Base: e.argv0Base, tokens: e.tokens)
    }
}

@Suite("NekoIPC 进程树与无头 CLI 模式探测")
struct ProcessAncestryDetectorTests {

    private static func makeProcArgs2(execPath: String, argv: [String], envp: [String] = []) -> [UInt8] {
        var bytes: [UInt8] = []
        var argc = Int32(argv.count)
        withUnsafeBytes(of: &argc) { bytes.append(contentsOf: $0) }
        bytes.append(contentsOf: execPath.utf8)
        bytes.append(0)
        // 模拟 XNU 指针边界对齐填充多个 \0
        while bytes.count % 8 != 0 {
            bytes.append(0)
        }
        for arg in argv {
            bytes.append(contentsOf: arg.utf8)
            bytes.append(0)
        }
        for env in envp {
            bytes.append(contentsOf: env.utf8)
            bytes.append(0)
        }
        return bytes
    }

    private static func node(
        pid: Int32,
        ppid: Int32,
        path: String,
        argv0: String? = nil,
        tokens: [SafeArgToken] = [],
        startSec: UInt64 = 100
    ) -> ProcessNodeSnapshot {
        ProcessNodeSnapshot(
            identity: ProcessIdentity(pid: pid, startTimeSec: startSec, startTimeUsec: 0),
            ppid: ppid,
            executablePath: path,
            argv0Base: argv0,
            tokens: tokens
        )
    }

    @Test("KERN_PROCARGS2 解析：空参数（--tools \"\"）严格满 argc 截断，绝不越界读入 envp 且不拷贝长 prompt")
    func procArgs2EmptyArgAndPromptSafety() throws {
        let hugePrompt = String(repeating: "密", count: 30_000)
        let raw = Self.makeProcArgs2(
            execPath: "/Users/dev/.hermes/node/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe",
            argv: [
                "/Users/dev/.hermes/node/bin/claude",
                "-p",
                "--tools",
                "",
                "--print=\(hugePrompt)",
                "--input-format=stream-json",
                "--effort",
                "high"
            ],
            envp: [
                // WHY-NOT: 单测假密钥夹具须运行时拼接，避免命中 export_public.sh 全仓密钥正则
                "ANTHROPIC_API_KEY=" + "sk-" + "ant-secret-must-never-appear",
                "GITHUB_TOKEN=" + "ghp_" + "never_read_this"
            ]
        )

        let parsed = try #require(DarwinProcessInspector.parseProcArgs2Buffer(raw))
        #expect(parsed.argv0Base == "claude")
        #expect(parsed.tokens == [
            .flag("-p"),
            .flag("--tools"),
            .empty,
            .flagWithValue("--print", nil),
            .flagWithValue("--input-format", "stream-json"),
            .flag("--effort"),
            .word("high")
        ])
    }

    @Test("规则 A：精准命中 agy/claude/codex/gemini 无头打印模式，且豁免 IDE 双向流式交互与 -- 边界")
    func headlessRuleDetectionAndExemptions() {
        // 1) agy --print=<prompt>
        let agyHeadless = [Self.node(
            pid: 10, ppid: 1, path: "/Users/dev/.local/bin/agy",
            tokens: [.flag("--model"), .word("gemini-4-neon-high"), .flagWithValue("--print", nil)]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(agyHeadless) == .procHeadless)

        // 2) claude.exe 组合短参 -cp 与官方 versions/<semver> 路径 -p
        let claudeCluster = [Self.node(
            pid: 11, ppid: 1, path: "/Users/dev/.hermes/node/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe",
            tokens: [.flag("-cp")]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(claudeCluster) == .procHeadless)

        let claudeNativeVer = [Self.node(
            pid: 12, ppid: 1, path: "/Users/dev/.local/share/claude/versions/2.1.89",
            tokens: [.flag("-p"), .word("summarize")]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(claudeNativeVer) == .procHeadless)

        // 3) codex 带全局选项后跟 exec
        let codexExec = [Self.node(
            pid: 13, ppid: 1, path: "/opt/homebrew/bin/codex",
            tokens: [.flag("-m"), .word("o3"), .flag("-C"), .word("/repo"), .word("exec"), .word("run tests")]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(codexExec) == .procHeadless)

        // 4) node 包装 gemini.js -p 与 codex.js exec
        let geminiNode = [Self.node(
            pid: 14, ppid: 1, path: "/Users/dev/.hermes/node/bin/node",
            tokens: [.word("/Users/dev/.hermes/node/lib/node_modules/@google/gemini-cli/bundle/gemini.js"), .flag("-p"), .word("check")]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(geminiNode) == .procHeadless)

        let codexNodeExec = [Self.node(
            pid: 15, ppid: 1, path: "/Users/dev/.hermes/node/bin/node",
            tokens: [.word("/Users/dev/.npm/lib/node_modules/@openai/codex/bin/codex.js"), .flag("--profile"), .word("fast"), .word("exec")]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(codexNodeExec) == .procHeadless)

        // --- 反例防误杀 ---
        // 5) `--` 终止符与带值选项 `-n -p` / `-mp` / `codex -C /tmp/exec`
        #expect(ProcessAncestryDetector.classifyAncestry([Self.node(
            pid: 20, ppid: 1, path: "/usr/local/bin/claude",
            tokens: [.doubleDash, .word("-p")]
        )]) == nil)
        #expect(ProcessAncestryDetector.classifyAncestry([Self.node(
            pid: 21, ppid: 1, path: "/usr/local/bin/claude",
            tokens: [.flag("-n"), .flag("-p")]
        )]) == nil)
        #expect(ProcessAncestryDetector.classifyAncestry([Self.node(
            pid: 22, ppid: 1, path: "/usr/local/bin/claude",
            tokens: [.flag("-mp")]
        )]) == nil)
        #expect(ProcessAncestryDetector.classifyAncestry([Self.node(
            pid: 23, ppid: 1, path: "/opt/homebrew/bin/codex",
            tokens: [.flag("-C"), .word("/tmp/exec")]
        )]) == nil)

        // 6) VS Code / Cursor 等 IDE 双向流式交互侧边栏插件（必须豁免）
        let ideStream = [Self.node(
            pid: 24, ppid: 1, path: "/Users/dev/.local/share/claude/versions/2.1.89",
            tokens: [
                .flag("--print"),
                .flag("--input-format"), .word("stream-json"),
                .flag("--output-format"), .word("stream-json"),
                .flag("--permission-prompt-tool"), .word("stdio")
            ]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(ideStream) == nil)

        let ideStreamEq = [Self.node(
            pid: 25, ppid: 1, path: "/usr/local/bin/claude",
            tokens: [
                .flag("--print"),
                .flagWithValue("--input-format", "stream-json"),
                .flagWithValue("--permission-prompts", "host")
            ]
        )]
        #expect(ProcessAncestryDetector.classifyAncestry(ideStreamEq) == nil)

        // 7) 正常桌面版交互（Claude.app、Codex.app 与 Antigravity.app）
        #expect(ProcessAncestryDetector.classifyAncestry([
            Self.node(pid: 26, ppid: 27, path: "/Users/dev/Library/Application Support/Claude/claude-code-fixed/a/claude.app/Contents/MacOS/claude", tokens: [.flag("--args-from-env")]),
            Self.node(pid: 27, ppid: 28, path: "/Applications/Claude.app/Contents/Helpers/disclaimer"),
            Self.node(pid: 28, ppid: 1, path: "/Applications/Claude.app/Contents/MacOS/Claude")
        ]) == nil)
        #expect(ProcessAncestryDetector.classifyAncestry([
            Self.node(pid: 31, ppid: 32, path: "/Applications/Codex.app/Contents/Resources/codex"),
            Self.node(pid: 32, ppid: 33, path: "/Applications/Codex.app/Contents/Frameworks/Codex Helper.app/Contents/MacOS/Codex Helper"),
            Self.node(pid: 33, ppid: 1, path: "/Applications/Codex.app/Contents/MacOS/Codex")
        ]) == nil)
        #expect(ProcessAncestryDetector.classifyAncestry([
            Self.node(pid: 29, ppid: 30, path: "/Applications/Antigravity.app/Contents/Resources/bin/language_server"),
            Self.node(pid: 30, ppid: 1, path: "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
        ]) == nil)
    }

    @Test("规则 B：真嵌套必拦，同源包装壳折叠防自误杀，IDE 内置终端手动聊天绝不误杀")
    func nestedDetectionWrapperFoldingAndIntegratedTerminalSafety() {
        // 1) Claude Code -> bash -> python3 -> agy（即使不带 --print 也算嵌套）
        let claudeToAgy = [
            Self.node(pid: 100, ppid: 99, path: "/Users/dev/.local/bin/agy"),
            Self.node(pid: 99, ppid: 98, path: "/usr/bin/python3"),
            Self.node(pid: 98, ppid: 97, path: "/bin/bash"),
            Self.node(pid: 97, ppid: 1, path: "/Users/dev/.hermes/node/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(claudeToAgy) == .procNested)

        // 2) Antigravity language_server -> zsh -> claude（Agent run_command 拉起 Claude）
        let agyToClaude = [
            Self.node(pid: 110, ppid: 109, path: "/Users/dev/.local/share/claude/versions/2.1.89"),
            Self.node(pid: 109, ppid: 108, path: "/bin/zsh"),
            Self.node(pid: 108, ppid: 107, path: "/Applications/Antigravity.app/Contents/Resources/bin/language_server_macos_arm"),
            Self.node(pid: 107, ppid: 1, path: "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(agyToClaude) == .procNested)

        // 3) Claude -> node(mcp-gemini/server.js) -> agy
        let mcpToAgy = [
            Self.node(pid: 120, ppid: 119, path: "/Users/dev/.local/bin/agy"),
            Self.node(pid: 119, ppid: 118, path: "/Users/dev/.hermes/node/bin/node", tokens: [.word("/Users/dev/.claude/mcp-servers/mcp-gemini/server.js")]),
            Self.node(pid: 118, ppid: 1, path: "/Users/dev/Library/Application Support/Claude/claude-code-fixed/a/claude.app/Contents/MacOS/claude")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(mcpToAgy) == .procNested)

        // 4) 同工具经 shell 重入：codex -> bash -> node(codex.js) -> codex-arm64
        let nestedCodex = [
            Self.node(pid: 130, ppid: 129, path: "/opt/codex/codex-aarch64-apple-darwin"),
            Self.node(pid: 129, ppid: 128, path: "/usr/local/bin/node", tokens: [.word("/opt/codex/bin/codex.js")]),
            Self.node(pid: 128, ppid: 127, path: "/bin/bash"),
            Self.node(pid: 127, ppid: 1, path: "/opt/codex/codex-aarch64-apple-darwin")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(nestedCodex) == .procNested)

        // --- 防自误杀与内置终端安全 ---
        // 5) 正常交互 npm codex（紧邻包装壳 node codex.js -> codex-arm64 折叠为 1）
        let normalNpmCodex = [
            Self.node(pid: 140, ppid: 139, path: "/opt/codex/codex-aarch64-apple-darwin"),
            Self.node(pid: 139, ppid: 138, path: "/usr/local/bin/node", tokens: [.word("/opt/codex/bin/codex.js")]),
            Self.node(pid: 138, ppid: 1, path: "/bin/zsh")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(normalNpmCodex) == nil)

        // 6) Antigravity 与 Claude Desktop 内置终端手工聊 claude（祖先只有 Helper/GUI，无 language_server/外层 claude）
        let agyTerminalClaude = [
            Self.node(pid: 150, ppid: 149, path: "/Users/dev/.hermes/node/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"),
            Self.node(pid: 149, ppid: 148, path: "/bin/zsh"),
            Self.node(pid: 148, ppid: 147, path: "/Applications/Antigravity.app/Contents/Frameworks/Antigravity Helper.app/Contents/MacOS/Antigravity Helper"),
            Self.node(pid: 147, ppid: 1, path: "/Applications/Antigravity.app/Contents/MacOS/Antigravity")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(agyTerminalClaude) == nil)

        let claudeDesktopTerminal = [
            Self.node(pid: 160, ppid: 159, path: "/Users/dev/.hermes/node/lib/node_modules/@anthropic-ai/claude-code/bin/claude.exe"),
            Self.node(pid: 159, ppid: 158, path: "/bin/bash"),
            Self.node(pid: 158, ppid: 157, path: "/Applications/Claude.app/Contents/Frameworks/Claude Helper.app/Contents/MacOS/Claude Helper"),
            Self.node(pid: 157, ppid: 1, path: "/Applications/Claude.app/Contents/MacOS/Claude")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(claudeDesktopTerminal) == nil)

        // 7) 无关第三方 language_server 绝不误判为 Antigravity
        let unrelatedLSP = [
            Self.node(pid: 170, ppid: 169, path: "/usr/local/bin/claude"),
            Self.node(pid: 169, ppid: 168, path: "/bin/zsh"),
            Self.node(pid: 168, ppid: 1, path: "/usr/local/bin/language_server")
        ]
        #expect(ProcessAncestryDetector.classifyAncestry(unrelatedLSP) == nil)
    }

    @Test("进程身份 (pid, startTime) 缓存复用、超 10 跳深链探测与同 PID 不同 startTime 刷新")
    func processCacheDeepChainAndPidReuse() {
        // 构造 14 跳嵌套链路：hook(500) -> sh(499) -> agy(498) -> 10 层中间进程 -> claude(400)
        var entries: [FakeProcessInspector.Entry] = [
            .init(identity: .init(pid: 500, startTimeSec: 50, startTimeUsec: 0), ppid: 499, path: "/bin/sh", argv0Base: "sh", tokens: []),
            .init(identity: .init(pid: 499, startTimeSec: 50, startTimeUsec: 0), ppid: 498, path: "/bin/sh", argv0Base: "sh", tokens: []),
            .init(identity: .init(pid: 498, startTimeSec: 40, startTimeUsec: 1), ppid: 497, path: "/Users/dev/.local/bin/agy", argv0Base: "agy", tokens: [])
        ]
        for hop in 0..<10 {
            let pid = Int32(497 - hop)
            let ppid = hop == 9 ? Int32(400) : Int32(496 - hop)
            entries.append(.init(
                identity: .init(pid: pid, startTimeSec: 30, startTimeUsec: 0),
                ppid: ppid,
                path: "/usr/bin/env",
                argv0Base: "env",
                tokens: []
            ))
        }
        entries.append(.init(
            identity: .init(pid: 400, startTimeSec: 10, startTimeUsec: 0),
            ppid: 1,
            path: "/Users/dev/.local/share/claude/versions/2.1.89",
            argv0Base: "claude",
            tokens: []
        ))

        let inspector = FakeProcessInspector(entries)
        let detector = ProcessAncestryDetector(inspector: inspector)

        // 首次调用穿透 14 跳命中 procNested
        #expect(detector.evaluate(hookPID: 500) == .procNested)
        let firstCalls = inspector.parsedArgsCalls.count
        #expect(firstCalls == 2) // 仅读取 agy(498) 与 claude(400)，中间 10 个 /usr/bin/env 全程零 KERN_PROCARGS2

        // 换一个新 hook 子进程（501 -> sh 502 -> 同一个 agy 498），应直接命中 (498, 40, 1) 缓存，parsedArgs 零新增调用
        inspector.update(.init(identity: .init(pid: 502, startTimeSec: 51, startTimeUsec: 0), ppid: 498, path: "/bin/sh", argv0Base: "sh", tokens: []))
        inspector.update(.init(identity: .init(pid: 501, startTimeSec: 51, startTimeUsec: 0), ppid: 502, path: "/bin/sh", argv0Base: "sh", tokens: []))
        #expect(detector.evaluate(hookPID: 501) == .procNested)
        #expect(inspector.parsedArgsCalls.count == firstCalls)

        // 同 PID 498 若被新启动的普通交互 agy 复用（startTimeSec 变化且 ppid=1），必须重新探测返回 nil
        inspector.update(.init(identity: .init(pid: 498, startTimeSec: 99, startTimeUsec: 7), ppid: 1, path: "/Users/dev/.local/bin/agy", argv0Base: "agy", tokens: []))
        #expect(detector.evaluate(hookPID: 501) == nil)
        #expect(inspector.parsedArgsCalls.count == firstCalls + 1)
    }
}

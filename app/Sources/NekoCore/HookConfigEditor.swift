import Darwin
import Foundation

/// 原生 Swift 6 家 AI 工具 Hook 配置文件（JSON）安全编辑器（零 CLT / 零 Python 依赖）。
/// 保证：校验合法 JSON、拒绝只读锁与失效软链、保留用户其他配置与同组第三方 Hook、沿软链改真实文件、
/// 写前时间戳备份、0600 临时文件 + 保持原权限 + rename 原子替换。
enum HookConfigEditor {
    struct EventSpec: Sendable, Equatable {
        let name: String
        let matcher: String?
    }

    struct TargetPlan {
        let settingsURL: URL
        let realURL: URL
        let existed: Bool
        let originalMode: mode_t?
        let changed: Bool
        let afterData: Data
        let tool: String
    }

    enum EditorError: Error, LocalizedError {
        case message(String)

        var errorDescription: String? {
            switch self {
            case .message(let text): return text
            }
        }
    }

    private static let notifyMatcher = "permission_prompt|elicitation_dialog|elicitation_url_dialog|agent_needs_input"

    /// 各家工具的 Hook 事件规格（与 scripts/install_claude_hook.sh 保持完全一致）
    static func eventSpecs(for tool: String) -> [EventSpec] {
        switch tool {
        case "codex":
            return [
                EventSpec(name: "UserPromptSubmit", matcher: nil),
                EventSpec(name: "PreToolUse", matcher: "*"),
                EventSpec(name: "PostToolUse", matcher: "*"),
                EventSpec(name: "PermissionRequest", matcher: "*"),
                EventSpec(name: "Interrupt", matcher: nil),
                EventSpec(name: "Stop", matcher: nil),
            ]
        case "workbuddy":
            return [
                EventSpec(name: "UserPromptSubmit", matcher: nil),
                EventSpec(name: "PreToolUse", matcher: "*"),
                EventSpec(name: "PostToolUse", matcher: "*"),
                EventSpec(name: "PermissionRequest", matcher: "*"),
                EventSpec(name: "Stop", matcher: nil),
            ]
        case "qoder":
            return [
                EventSpec(name: "UserPromptSubmit", matcher: nil),
                EventSpec(name: "PreToolUse", matcher: "*"),
                EventSpec(name: "PostToolUse", matcher: "*"),
                EventSpec(name: "PermissionRequest", matcher: "*"),
                EventSpec(name: "Stop", matcher: nil),
                EventSpec(name: "PostToolUseFailure", matcher: "*"),
            ]
        case "qoder-cn":
            return [
                EventSpec(name: "UserPromptSubmit", matcher: nil),
                EventSpec(name: "PreToolUse", matcher: "*"),
                EventSpec(name: "PostToolUse", matcher: "*"),
                EventSpec(name: "PermissionRequest", matcher: "*"),
                EventSpec(name: "Stop", matcher: nil),
                EventSpec(name: "PostToolUseFailure", matcher: "*"),
                EventSpec(name: "StopFailure", matcher: nil),
            ]
        case "trae":
            return [
                EventSpec(name: "UserPromptSubmit", matcher: nil),
                EventSpec(name: "PreToolUse", matcher: nil),
                EventSpec(name: "PostToolUse", matcher: nil),
                EventSpec(name: "Notification", matcher: "permission_prompt|ask_user_question|document_review|browser_interaction"),
                EventSpec(name: "Stop", matcher: nil),
            ]
        default:
            // claude / codebuddy
            var specs: [EventSpec] = [
                EventSpec(name: "UserPromptSubmit", matcher: nil),
                EventSpec(name: "PreToolUse", matcher: "*"),
                EventSpec(name: "PostToolUse", matcher: "*"),
                EventSpec(name: "PostToolUseFailure", matcher: "*"),
                EventSpec(name: "SubagentStop", matcher: nil),
                EventSpec(name: "Stop", matcher: nil),
                EventSpec(name: "StopFailure", matcher: nil),
                EventSpec(name: "Notification", matcher: notifyMatcher),
            ]
            if tool == "claude" {
                specs.append(EventSpec(name: "PermissionRequest", matcher: "*"))
            }
            return specs
        }
    }

    /// 识别任意来源仓/源码解压目录名（含 gemini-neko-pet、gemini-neko-pet-main、gemini-neko-pet-main 2、gemini-neko-pet-0.3.3 等），绝不误伤无关插件
    private static func matchesRepoDispatchPath(_ rawPath: String) -> Bool {
        let parts = rawPath.split(separator: "/", omittingEmptySubsequences: true)
        guard parts.count >= 4 else { return false }
        let n = parts.count
        guard parts[n - 3] == "plugin", parts[n - 2] == "hooks", parts[n - 1] == "dispatch.sh" else {
            return false
        }
        let repoDir = parts[n - 4]
        let prefix = "gemini-neko-pet"
        guard repoDir.hasPrefix(prefix) else { return false }
        if repoDir.count == prefix.count { return true }
        let nextIdx = repoDir.index(repoDir.startIndex, offsetBy: prefix.count)
        return ["-", "_", " ", "."].contains(repoDir[nextIdx])
    }

    static func isOurCommand(_ command: String, dispatchScriptPath: String? = nil) -> Bool {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let extracted = extractScriptPath(from: trimmed)
        let wholeUnquoted = unquoteShellPath(trimmed)
        if let dispatchScriptPath, !dispatchScriptPath.isEmpty {
            if command.contains(dispatchScriptPath) || extracted == dispatchScriptPath || wholeUnquoted == dispatchScriptPath {
                return true
            }
        }
        if matchesRepoDispatchPath(extracted) || matchesRepoDispatchPath(wholeUnquoted) || matchesRepoDispatchPath(trimmed) {
            return true
        }
        return [
            "GeminiNekoPet/connect/plugin/hooks/dispatch.sh",
            ".app/Contents/Resources/connect/plugin/hooks/dispatch.sh",
        ].contains { command.contains($0) || extracted.contains($0) }
    }

    /// 常规路径保持双引号（防止使现有 Codex 用户的 /hooks 信任白名单失效），仅含特殊 Shell 字符时改单引号转义
    static func quoteDispatchPath(_ path: String) -> String {
        let specialChars = CharacterSet(charactersIn: "$`\\\"\n")
        if path.rangeOfCharacter(from: specialChars) != nil {
            let escaped = path.replacingOccurrences(of: "'", with: "'\"'\"'")
            return "'\(escaped)'"
        }
        return "\"\(path)\""
    }

    /// 解析写入配置的 `<quoted_script> <EventName>` 命令，还原真实脚本路径（兼容含单引号转义的 shlex 路径）
    static func extractScriptPath(from command: String) -> String {
        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix: String
        if let lastSpace = trimmed.lastIndex(of: " ") {
            prefix = String(trimmed[..<lastSpace]).trimmingCharacters(in: .whitespaces)
        } else {
            prefix = trimmed
        }
        return unquoteShellPath(prefix)
    }

    private static func unquoteShellPath(_ raw: String) -> String {
        if raw.hasPrefix("\""), raw.hasSuffix("\""), raw.count >= 2 {
            return String(raw.dropFirst().dropLast())
        }
        // 解析任意混合单/双引号片段（覆盖 shlex.quote 产生的 '...' "'" '...' 与 '\''）
        var result = ""
        var inSingle = false
        var inDouble = false
        var i = raw.startIndex
        while i < raw.endIndex {
            let ch = raw[i]
            if inSingle {
                if ch == "'" {
                    inSingle = false
                } else {
                    result.append(ch)
                }
            } else if inDouble {
                if ch == "\"" {
                    inDouble = false
                } else if ch == "\\", raw.index(after: i) < raw.endIndex {
                    i = raw.index(after: i)
                    result.append(raw[i])
                } else {
                    result.append(ch)
                }
            } else {
                if ch == "'" {
                    inSingle = true
                } else if ch == "\"" {
                    inDouble = true
                } else if ch == "\\", raw.index(after: i) < raw.endIndex {
                    i = raw.index(after: i)
                    result.append(raw[i])
                } else {
                    result.append(ch)
                }
            }
            i = raw.index(after: i)
        }
        return result
    }

    /// 检查已存在目标文件是否被用户设为只读锁（0444 等）
    static func isReadOnlyExistingFile(atPath path: String) -> Bool {
        var st = stat()
        guard stat(path, &st) == 0 else { return false }
        if (st.st_mode & 0o222) == 0 { return true }
        return access(path, W_OK) != 0
    }

    /// 剥离可选的 3 字节 UTF-8 BOM，确保带 BOM 的配置文件与纯 BOM 空文件能与 Python utf-8-sig 对拍
    static func strippingUTF8BOM(_ data: Data) -> Data {
        if data.count >= 3,
           data[data.startIndex] == 0xEF,
           data[data.index(after: data.startIndex)] == 0xBB,
           data[data.index(data.startIndex, offsetBy: 2)] == 0xBF {
            return Data(data.dropFirst(3))
        }
        return data
    }

    /// 批量修改多个配置文件：安装阶段两阶段全预检再提交（防半完成态）；卸载阶段逐目标 best-effort 清理（防单版坏配置连坐卡死健康版）
    static func applyBatch(
        targets: [(tool: String, settingsURL: URL)],
        dispatchScriptURL: URL,
        install: Bool
    ) throws {
        let dispatchPath = dispatchScriptURL.standardizedFileURL.path
        if install {
            var plans: [TargetPlan] = []
            plans.reserveCapacity(targets.count)
            for item in targets {
                let plan = try preparePlan(
                    tool: item.tool,
                    settingsURL: item.settingsURL,
                    dispatchScriptPath: dispatchPath,
                    install: true
                )
                plans.append(plan)
            }
            for plan in plans where plan.changed {
                try commit(plan)
            }
        } else {
            var failures: [String] = []
            for item in targets {
                do {
                    let plan = try preparePlan(
                        tool: item.tool,
                        settingsURL: item.settingsURL,
                        dispatchScriptPath: dispatchPath,
                        install: false
                    )
                    if plan.changed {
                        try commit(plan)
                    }
                } catch {
                    failures.append(error.localizedDescription)
                }
            }
            if !failures.isEmpty {
                throw EditorError.message(failures.joined(separator: "；"))
            }
        }
    }

    private static func preparePlan(
        tool: String,
        settingsURL: URL,
        dispatchScriptPath: String,
        install: Bool
    ) throws -> TargetPlan {
        let fm = FileManager.default
        let settingsPath = settingsURL.path

        // 1) 拒绝失效软链接，沿有效软链接定位真实目标文件
        var linkStat = stat()
        let isSymlink = (lstat(settingsPath, &linkStat) == 0) && ((linkStat.st_mode & S_IFMT) == S_IFLNK)
        let targetExists = fm.fileExists(atPath: settingsPath)
        if isSymlink && !targetExists {
            throw EditorError.message("设置文件是一个失效的软链接，已拒绝修改（\(settingsPath)）")
        }
        let realURL = settingsURL.resolvingSymlinksInPath().standardizedFileURL
        let realPath = realURL.path

        // 2) 读取并校验现有文件
        var rootDict: [String: Any] = [:]
        var originalMode: mode_t?
        if targetExists {
            var st = stat()
            guard stat(realPath, &st) == 0 else {
                throw EditorError.message("无法访问配置文件，请检查权限（\(settingsPath)）")
            }
            if (st.st_mode & S_IFMT) == S_IFDIR {
                throw EditorError.message("配置路径是一个文件夹而不是文件，已拒绝修改（\(settingsPath)）")
            }
            originalMode = st.st_mode & 0o777
            guard access(realPath, R_OK) == 0 else {
                throw EditorError.message("没有权限读取配置文件，请检查文件权限后再试（\(settingsPath)）")
            }
            let rawData: Data
            do {
                rawData = try Data(contentsOf: realURL)
            } catch {
                throw EditorError.message("读取配置文件失败：\(error.localizedDescription)")
            }
            let normalizedData = strippingUTF8BOM(rawData)
            guard let rawText = String(data: normalizedData, encoding: .utf8) else {
                throw EditorError.message("配置文件不是有效的 UTF-8 文本，已拒绝修改（\(settingsPath)）")
            }
            if !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let parsed: Any
                do {
                    parsed = try JSONSerialization.jsonObject(with: normalizedData)
                } catch {
                    throw EditorError.message("目标文件不是合法 JSON，已拒绝修改（如包含 // 注释请先去掉）")
                }
                guard let dict = parsed as? [String: Any] else {
                    throw EditorError.message("目标文件根节点必须是 JSON 对象（\(settingsPath)）")
                }
                rootDict = dict
            }
        } else if !install {
            // 卸载时目标文件不存在，无需修改
            return TargetPlan(
                settingsURL: settingsURL,
                realURL: realURL,
                existed: false,
                originalMode: nil,
                changed: false,
                afterData: Data(),
                tool: tool
            )
        }

        // 3) 校验并计算目标 JSON
        let beforeCanonical: Data? = targetExists ? try canonicalJSONData(rootDict) : nil
        var updated = rootDict
        var hooksSection: [String: Any]
        if let rawHooks = updated["hooks"] {
            guard let dict = rawHooks as? [String: Any] else {
                throw EditorError.message("现有配置中 hooks 字段不是对象，已拒绝修改。")
            }
            hooksSection = dict
        } else {
            hooksSection = [:]
        }

        if install {
            let quotedScript = quoteDispatchPath(dispatchScriptPath)
            for spec in eventSpecs(for: tool) {
                let existingList: [Any]
                if let rawList = hooksSection[spec.name] {
                    guard let arr = rawList as? [Any] else {
                        throw EditorError.message("hooks.\(spec.name) 不是数组，已拒绝修改。")
                    }
                    existingList = arr
                } else {
                    existingList = []
                }
                var cleaned = stripOurEntries(from: existingList, dispatchScriptPath: dispatchScriptPath)
                var newEntry: [String: Any] = [
                    "hooks": [
                        [
                            "type": "command",
                            "command": "\(quotedScript) \(spec.name)",
                            "timeout": 2,
                        ] as [String: Any]
                    ]
                ]
                if let matcher = spec.matcher {
                    newEntry["matcher"] = matcher
                }
                cleaned.append(newEntry)
                hooksSection[spec.name] = cleaned
            }
            if tool == "trae", updated["version"] == nil {
                updated["version"] = 1
            }
            updated["hooks"] = hooksSection
        } else {
            for eventName in Array(hooksSection.keys) {
                guard let existingList = hooksSection[eventName] as? [Any] else { continue }
                let cleaned = stripOurEntries(from: existingList, dispatchScriptPath: dispatchScriptPath)
                if cleaned.isEmpty {
                    hooksSection.removeValue(forKey: eventName)
                } else {
                    hooksSection[eventName] = cleaned
                }
            }
            if hooksSection.isEmpty {
                updated.removeValue(forKey: "hooks")
            } else {
                updated["hooks"] = hooksSection
            }
        }

        let afterCanonical = try canonicalJSONData(updated)
        let changed = !targetExists || beforeCanonical != afterCanonical

        // 4) 仅当确实要落盘时预检只读文件锁与父目录写权限（绝不在预检失败后留备份垃圾）
        if changed {
            if targetExists && isReadOnlyExistingFile(atPath: realPath) {
                throw EditorError.message("配置文件被设为只读，已拒绝修改，请先取消只读权限后再试（\(settingsPath)）")
            }
            let parentDir = realURL.deletingLastPathComponent().path
            if fm.fileExists(atPath: parentDir) && access(parentDir, W_OK) != 0 {
                throw EditorError.message("没有权限写入配置目录，请检查文件夹读写权限后再试（\(parentDir)）")
            }
            let settingsParent = settingsURL.deletingLastPathComponent().path
            if targetExists && fm.fileExists(atPath: settingsParent) && access(settingsParent, W_OK) != 0 {
                throw EditorError.message("没有权限在该目录创建备份文件，请检查文件夹读写权限后再试（\(settingsParent)）")
            }
        }

        return TargetPlan(
            settingsURL: settingsURL,
            realURL: realURL,
            existed: targetExists,
            originalMode: originalMode,
            changed: changed,
            afterData: afterCanonical,
            tool: tool
        )
    }

    private static func commit(_ plan: TargetPlan) throws {
        let fm = FileManager.default
        let realParent = plan.realURL.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: realParent, withIntermediateDirectories: true)
        } catch {
            throw EditorError.message("无法创建配置目录，请检查权限：\(error.localizedDescription)")
        }

        // 写前保留时间戳备份（同秒冲突自动顺延 .1/.2）
        if plan.existed {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let ts = formatter.string(from: Date())
            var backupPath = "\(plan.settingsURL.path).bak.\(ts)"
            var suffix = 1
            while fm.fileExists(atPath: backupPath) {
                backupPath = "\(plan.settingsURL.path).bak.\(ts).\(suffix)"
                suffix += 1
            }
            do {
                try fm.copyItem(atPath: plan.realURL.path, toPath: backupPath)
            } catch {
                throw EditorError.message("备份原配置失败，已中止修改，请检查目录读写权限")
            }
        }

        // 在 realURL 同目录以 0600 建临时文件，写完后恢复原权限再 rename 原子替换，绝不暴露敏感 env 权限窗口
        let tmpURL = realParent.appendingPathComponent(".settings.\(UUID().uuidString).tmp")
        let tmpPath = tmpURL.path
        let fd = Darwin.open(tmpPath, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
        guard fd >= 0 else {
            let errText = String(cString: strerror(errno))
            throw EditorError.message("没有权限写入配置目录（\(errText)）")
        }

        var writtenOK = false
        defer {
            if !writtenOK {
                _ = Darwin.unlink(tmpPath)
            }
        }

        let writeErr: Int32 = plan.afterData.withUnsafeBytes { rawBuf -> Int32 in
            guard let base = rawBuf.baseAddress else { return 0 }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let n = Darwin.write(fd, base.advanced(by: offset), remaining)
                if n < 0 {
                    if errno == EINTR { continue }
                    return errno
                }
                offset += n
                remaining -= n
            }
            return 0
        }
        let closeRC = Darwin.close(fd)
        if writeErr != 0 || closeRC != 0 {
            throw EditorError.message("写入配置文件失败，请检查磁盘空间与目录权限")
        }

        if let mode = plan.originalMode {
            _ = Darwin.chmod(tmpPath, mode)
        }
        guard Darwin.rename(tmpPath, plan.realURL.path) == 0 else {
            let errText = String(cString: strerror(errno))
            throw EditorError.message("替换配置文件失败，请检查目录读写权限（\(errText)）")
        }
        writtenOK = true
    }

    private static func stripOurEntries(from eventList: [Any], dispatchScriptPath: String) -> [Any] {
        var cleaned: [Any] = []
        cleaned.reserveCapacity(eventList.count)
        for item in eventList {
            guard var entry = item as? [String: Any] else {
                cleaned.append(item)
                continue
            }
            if let innerHooks = entry["hooks"] as? [Any] {
                let keptHooks = innerHooks.filter { inner in
                    guard let dict = inner as? [String: Any],
                          let cmd = dict["command"] as? String else {
                        return true
                    }
                    return !isOurCommand(cmd, dispatchScriptPath: dispatchScriptPath)
                }
                if !keptHooks.isEmpty {
                    entry["hooks"] = keptHooks
                    cleaned.append(entry)
                }
            } else if let cmd = entry["command"] as? String,
                      isOurCommand(cmd, dispatchScriptPath: dispatchScriptPath) {
                continue
            } else {
                cleaned.append(entry)
            }
        }
        return cleaned
    }

    private static func canonicalJSONData(_ object: [String: Any]) throws -> Data {
        do {
            // WHY-NOT: 必须传 .withoutEscapingSlashes，否则 JSONSerialization 会把所有路径与 URL 的 / 转义成 \/，
            // 污染用户配置并破坏依赖原始路径字面的校验与 Codex 白名单。
            var data = try JSONSerialization.data(
                withJSONObject: object,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            data.append(0x0A)
            return data
        } catch {
            throw EditorError.message("序列化 JSON 配置失败：\(error.localizedDescription)")
        }
    }
}

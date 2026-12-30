import Foundation

/// 把安装包里的 Claude Code / Codex 接入脚本放到数据目录，AI 工具一律从那里调用。
/// WHY-NOT: 不能让 AI 工具直接调用 App 包里的脚本：从网上下载的包带隔离标记，没做苹果公证时每次调用都会被系统拦下并弹窗；
/// App 被挪走或删掉后也会一直报错。也不能用 copyItem，它会把隔离标记一起拷过来，所以读出内容重新写。
public enum ConnectKitInstaller {
    /// 已下线的旧脚本，升级时从数据目录清掉，避免老用户的插件继续调用
    private static let retiredRelativePaths = ["plugin/hooks/session_start.sh"]

    public static func install(from source: URL, to destination: URL) {
        let fm = FileManager.default
        for stale in retiredRelativePaths {
            let target = destination.appendingPathComponent(stale)
            if fm.fileExists(atPath: target.path) {
                try? fm.removeItem(at: target)
            }
        }
        guard let paths = try? fm.subpathsOfDirectory(atPath: source.path) else { return }
        for path in paths {
            let from = source.appendingPathComponent(path)
            let target = destination.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: from.path, isDirectory: &isDirectory), !isDirectory.boolValue else { continue }
            do {
                let data = try Data(contentsOf: from)
                let mode = path.hasSuffix(".sh") ? 0o755 : 0o644
                let current = (try? fm.attributesOfItem(atPath: target.path))?[.posixPermissions] as? Int
                if current == mode, (try? Data(contentsOf: target)) == data { continue }
                try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                // 先写好临时文件再整体换上，AI 正在调用时也不会读到半个脚本
                let partial = target.deletingLastPathComponent().appendingPathComponent(".\(target.lastPathComponent).partial")
                try data.write(to: partial)
                try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: partial.path)
                guard rename(partial.path, target.path) == 0 else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "errno=\(errno)"])
                }
            } catch {
                fputs("[ConnectKitInstaller] 放置 \(path) 失败: \(error.localizedDescription)\n", stderr)
            }
        }
    }
}

import AppKit
import Darwin
import Foundation
import NekoIPC

// WHY-NOT: Darwin 模块同时导出 struct flock 与 C 函数 flock(2)，Swift 侧直接调用易触发类型名遮蔽；
// 通过精确符号绑定调用系统 flock(2)，零歧义且保留原生 BSD 独占锁语义。
@_silgen_name("flock")
private func posixFlock(_ fd: Int32, _ operation: Int32) -> Int32

/// 持有单实例独占文件锁句柄，进程退出时由内核自动释放。
@MainActor
private enum SingleInstanceLock {
    static var fd: Int32 = -1

    /// 在任何 Socket 监听或配置读写之前获取独占单实例锁：
    /// - 必须带 `O_CLOEXEC`，防止 `edge-tts` 等子进程继承 fd 导致重启死锁；
    /// - 仅在 `errno == EWOULDBLOCK` 时判定已有实例运行，避免目录/权限异常误杀首次启动。
    static func acquireOrExit() {
        if ProcessInfo.processInfo.environment["NEKO_ALLOW_MULTI_INSTANCE"] == "1" {
            return
        }

        let lockPath = ProcessInfo.processInfo.environment["NEKO_INSTANCE_LOCK_PATH"]
            ?? FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Application Support/GeminiNekoPet/.instance.lock").path
        let lockDir = URL(fileURLWithPath: lockPath).deletingLastPathComponent()

        do {
            try FileManager.default.createDirectory(at: lockDir, withIntermediateDirectories: true)
            _ = Darwin.chmod(lockDir.path, 0o700)
        } catch {
            fputs("[InstanceLock] 创建锁目录失败（继续启动）: \(error.localizedDescription)\n", stderr)
            return
        }

        let handle = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard handle >= 0 else {
            fputs("[InstanceLock] 打开锁文件失败 errno=\(errno)（继续启动）\n", stderr)
            return
        }

        if posixFlock(handle, LOCK_EX | LOCK_NB) != 0 {
            let err = errno
            Darwin.close(handle)
            if err == EWOULDBLOCK {
                // 二次双击启动冲突时，优先经 Unix Socket 唤醒已在运行的旧实例（解除隐藏并前置）
                if ProcessInfo.processInfo.environment["NEKO_DISABLE_WAKE_ON_DUPLICATE"] != "1" {
                    let wakeSocketPath: String?
                    if let explicitSock = ProcessInfo.processInfo.environment["NEKO_WAKE_SOCKET_PATH"] {
                        wakeSocketPath = explicitSock
                    } else if ProcessInfo.processInfo.environment["NEKO_INSTANCE_LOCK_PATH"] == nil {
                        wakeSocketPath = NekoIPCDefaults.socketPath
                    } else {
                        // 隔离测试自定义了锁路径且未显式指定唤醒 Socket 时，避免误打扰宿主实例
                        wakeSocketPath = nil
                    }
                    if let wakeSocketPath {
                        let woke = UnixSocketClient.sendWake(socketPath: wakeSocketPath, timeoutMs: 350)
                        fputs("[InstanceLock] 检测到已有 GeminiNekoPet 实例运行，唤醒结果=\(woke ? "ok" : "skipped")，退出重复进程。\n", stderr)
                    } else {
                        fputs("[InstanceLock] 检测到已有 GeminiNekoPet 实例运行，退出重复进程。\n", stderr)
                    }
                } else {
                    fputs("[InstanceLock] 检测到已有 GeminiNekoPet 实例运行，退出重复进程。\n", stderr)
                }
                // 触发 0 返回码，避免 LaunchAgent KeepAlive.SuccessfulExit=false 误判崩溃循环拉起
                exit(0)
            }
            fputs("[InstanceLock] flock 返回异常 errno=\(err)（继续启动）\n", stderr)
            return
        }

        fd = handle
    }
}

@MainActor
private func launchApp() {
    SingleInstanceLock.acquireOrExit()
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}

launchApp()

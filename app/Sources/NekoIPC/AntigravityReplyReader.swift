import Darwin
import Foundation

/// Antigravity 的 Stop 不带回复正文，从它自己的对话记录末尾读最后一条回复（只读，不在主线程或 Hook 同步路径调用）
enum AntigravityReplyReader {
    private static let maxTailBytes = 128 * 1024

    static func lastReply(atPath path: String) -> String? {
        // WHY-NOT: 与 SubagentTranscriptDetector 相同，非阻塞打开再确认是常规文件，防管道卡住队列
        let fd = Darwin.open(path, O_RDONLY | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var st = stat()
        guard Darwin.fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        let offset = max(0, Int(st.st_size) - maxTailBytes)
        guard (try? handle.seek(toOffset: UInt64(offset))) != nil,
              let data = try? handle.read(upToCount: maxTailBytes) else { return nil }

        for line in data.split(separator: UInt8(ascii: "\n")).reversed() {
            guard let step = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let type = step["type"] as? String else { continue }
            // 倒着先碰到你的话，说明这一轮的回复还没写进来，宁可不显示也别拿上一轮的
            if type == "USER_INPUT" { return nil }
            if type == "PLANNER_RESPONSE" { return step["content"] as? String }
        }
        return nil
    }
}

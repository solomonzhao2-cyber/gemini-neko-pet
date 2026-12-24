import Foundation
import Testing
@testable import NekoIPC

@Suite("对话标题与查看记录读取")
struct ConversationRecordReaderTests {
    @Test("读出两家的标题与查看时间；认出当前停留的对话；坏文件与缺目录不影响")
    func readsBothSources() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("neko-records-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(ConversationRecordReader(home: home).records().isEmpty)

        let claude = home.appendingPathComponent("Library/Application Support/Claude/claude-code-sessions/acc/org")
        let agy = home.appendingPathComponent(".gemini/antigravity/annotations")
        for dir in [claude, agy] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        func write(_ dir: URL, _ name: String, _ text: String) throws {
            try Data(text.utf8).write(to: dir.appendingPathComponent(name))
        }
        try write(claude, "local_1.json", #"{"sessionId":"local_1-a","cliSessionId":"c1","title":"修登录页","lastFocusedAt":1798085609881}"#)
        try write(claude, "local_2.json", #"{"sessionId":"local_2","isArchived":true,"cliSessionId":"c2","title":"  ","lastFocusedAt":1798085676729}"#)
        try write(claude, "local_3.json", #"{"cliSessionId":"c3""#)
        try write(claude, "local_4.json", #"{"sessionId":"local_4&x=1","cliSessionId":"c4","title":"格式变了"}"#)
        // 切换对话时两个会记在同一秒，只差纳秒
        try write(agy, "g1.pbtxt", #"title:"\344\270\255 \"a\""  last_user_view_time:{seconds:1798085666  nanos:100}"#)
        try write(agy, "g2.pbtxt", "title: \"计划\"\nlast_user_view_time: {\n  seconds: 1798085666\n  nanos: 900000000\n}\n")

        let reader = ConversationRecordReader(home: home)
        let records = reader.records()
        #expect(Set(records.keys) == ["c1", "c2", "c4", "g1", "g2"])
        #expect(records["c1"]?.title == "修登录页")
        #expect(records["c1"]?.view?.isCurrent == false)
        #expect(records["c2"]?.title == nil)
        #expect(records["c2"]?.view?.isCurrent == true)
        #expect(records["c4"]?.view == nil)
        #expect(records["g1"]?.title == "中 \"a\"")
        #expect(records["g1"]?.view?.isCurrent == false)
        #expect(records["g2"]?.title == "计划")
        #expect(records["g2"]?.view?.isCurrent == true)
        // 直达链接：归档的、编号格式不对的、Antigravity 的都没有
        #expect(records["c1"]?.openURL?.absoluteString == "claude://code/continue?session=local_1-a")
        #expect(["c2", "c4", "g1", "g2"].allSatisfy { records[$0]?.openURL == nil })
        #expect(reader.records() == records)
    }
}

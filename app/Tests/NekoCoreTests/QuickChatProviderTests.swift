import Foundation
import Testing
@testable import NekoCore

@Suite("聊一句：服务商、引导与报错")
struct QuickChatProviderTests {
    @Test("由地址认出服务商，仿冒域名不算")
    func detectProvider() {
        for provider in QuickChatProvider.allCases where provider != .custom {
            #expect(QuickChatProvider.detect(baseURL: provider.baseURL) == provider)
            #expect(QuickChatProvider.detect(baseURL: provider.baseURL + "/") == provider)
        }
        #expect(QuickChatProvider.detect(baseURL: "https://api.openai.com.evil.com/v1") == .custom)
        #expect(QuickChatProvider.detect(baseURL: "http://192.168.1.20:11434/v1") == .custom)
        #expect(QuickChatProvider.detect(baseURL: "") == .custom)
    }

    @Test("OpenAI 请求不带 temperature，其它照旧")
    func temperatureField() throws {
        func body(_ provider: QuickChatProvider) throws -> String {
            let payload = QuickChatRequestPayload(
                model: "m", messages: [], temperature: QuickChatProvider.temperature(baseURL: provider.baseURL))
            return String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
        }
        #expect(try !body(.openai).contains("temperature"))
        #expect(try body(.gemini).contains("temperature"))
    }

    @Test("该填密钥的没填才拦，本地和自定义不拦")
    func offlineCheck() {
        #expect(QuickChatSetupIssue.offlineCheck(baseURL: QuickChatProvider.gemini.baseURL, apiKey: "  ") == .missingAPIKey(.gemini))
        #expect(QuickChatSetupIssue.offlineCheck(baseURL: QuickChatProvider.gemini.baseURL, apiKey: "k") == nil)
        #expect(QuickChatSetupIssue.offlineCheck(baseURL: QuickChatProvider.local.baseURL, apiKey: "") == nil)
        #expect(QuickChatSetupIssue.offlineCheck(baseURL: "http://192.168.1.20/v1", apiKey: "") == nil)
    }

    @Test("本地模型装没装：空列表、已装、省略 latest、看不懂的响应")
    func localCheck() {
        func check(_ json: String, _ model: String) -> QuickChatSetupIssue? {
            QuickChatSetupIssue.localCheck(modelListJSON: Data(json.utf8), model: model)
        }
        #expect(check(#"{"object":"list","data":null}"#, "a:7b") == .localModelMissing("a:7b"))
        #expect(check(#"{"data":[{"id":"a:7b"}]}"#, "a:7b") == nil)
        #expect(check(#"{"data":[{"id":"a:latest"}]}"#, "a") == nil)
        #expect(check("not json", "a") == nil)
    }

    /// 前三条是 2026-12-24 用假密钥 / 假模型名实测到的真实响应
    @Test("报错翻成大白话")
    func httpAdvice() {
        func say(_ status: Int, _ detail: String, _ provider: QuickChatProvider) -> String {
            QuickChatFailureAdvice.http(status: status, detail: detail, baseURL: provider.baseURL, model: "m1")
        }
        #expect(say(400, #"[{"error":{"code":400,"message":"Please pass a valid API key","status":"INVALID_ARGUMENT"}}]"#, .gemini).contains("密钥不对"))
        #expect(say(401, #"{"error":{"message":"Authentication Fails"}}"#, .deepseek).contains("密钥不对"))
        #expect(say(404, #"{"error":{"message":"model 'm1' not found"}}"#, .local).contains("本地还没有「m1」"))
        #expect(say(402, "Insufficient Balance", .deepseek).contains("额度用完"))
        #expect(say(429, #"{"error":{"code":"insufficient_quota"}}"#, .openai).contains("充值"))
        #expect(say(429, "RESOURCE_EXHAUSTED", .gemini).contains("太频繁"))
        #expect(say(400, "User location is not supported for the API use.", .gemini).contains("地区"))
        #expect(say(503, "", .openai).contains("服务器"))
        #expect(say(400, "bad field", .openai).contains("bad field"))
    }

    @Test("连不上时分清本地没开和网络问题")
    func networkAdvice() {
        func say(_ code: URLError.Code, _ provider: QuickChatProvider) -> String {
            QuickChatFailureAdvice.network(code: code, detail: "x", baseURL: provider.baseURL)
        }
        #expect(say(.cannotConnectToHost, .local).contains("Ollama"))
        #expect(say(.notConnectedToInternet, .gemini).contains("联网"))
        #expect(say(.cannotFindHost, .openai).contains("换一家"))
    }
}

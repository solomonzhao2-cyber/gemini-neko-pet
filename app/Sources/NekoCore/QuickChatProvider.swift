import Foundation

/// 「聊一句」可选的 AI 服务商；不落盘，始终由已保存的接口地址反推，避免两处记录打架
public enum QuickChatProvider: String, CaseIterable, Sendable {
    case gemini
    case deepseek
    case openai
    case local
    case custom

    public var title: String {
        switch self {
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        case .openai: return "OpenAI"
        case .local: return "本地模型"
        case .custom: return "自定义"
        }
    }

    /// 选中后自动填好的地址；自定义由用户自己填
    public var baseURL: String {
        switch self {
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .deepseek: return "https://api.deepseek.com"
        case .openai: return "https://api.openai.com/v1"
        case .local: return "http://localhost:11434/v1"
        case .custom: return ""
        }
    }

    public var defaultModel: String {
        switch self {
        case .gemini: return "gemini-flash-latest"
        case .deepseek: return "deepseek-flash"
        case .openai: return "gpt-6-luna"
        case .local: return "qwen2.5:7b"
        case .custom: return ""
        }
    }

    /// 自定义接口可能是局域网里的免密钥服务，所以不强制
    public var requiresAPIKey: Bool {
        switch self {
        case .gemini, .deepseek, .openai: return true
        case .local, .custom: return false
        }
    }

    /// 申请密钥（本地模型则是下载 Ollama）的网页
    public var helpURL: URL? {
        switch self {
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .local: return URL(string: "https://ollama.com/download")
        case .custom: return nil
        }
    }

    public static func detect(baseURL: String) -> QuickChatProvider {
        if QuickChatEndpointPolicy.isLoopbackEndpoint(baseURL: baseURL) { return .local }
        let host = QuickChatEndpointPolicy.resolveChatCompletionsURL(baseURL: baseURL)?.host?.lowercased()
        return [QuickChatProvider.gemini, .deepseek, .openai].first {
            URL(string: $0.baseURL)?.host == host
        } ?? .custom
    }

    /// OpenAI 新模型开着推理时不接受 temperature，带上会直接报错
    public static func temperature(baseURL: String) -> Double? {
        detect(baseURL: baseURL) == .openai ? nil : 0.75
    }
}

/// 还差哪一步才能聊；nil 表示可以直接聊
public enum QuickChatSetupIssue: Equatable, Sendable {
    case missingAPIKey(QuickChatProvider)
    case localNotRunning
    case localModelMissing(String)

    /// 不联网就能判断的部分：该填密钥的没填
    public static func offlineCheck(baseURL: String, apiKey: String) -> QuickChatSetupIssue? {
        let provider = QuickChatProvider.detect(baseURL: baseURL)
        let hasKey = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return provider.requiresAPIKey && !hasKey ? .missingAPIKey(provider) : nil
    }

    /// 从本地模型列表（`/v1/models` 响应体）判断要用的模型装没装；看不懂的响应不拦人
    public static func localCheck(modelListJSON: Data, model: String) -> QuickChatSetupIssue? {
        guard let root = try? JSONSerialization.jsonObject(with: modelListJSON) as? [String: Any],
              root.keys.contains("data") else { return nil }
        // Ollama 一个模型都没装时 data 是 null
        let ids = (root["data"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
        let installed = ids.contains(model) || ids.contains("\(model):latest")
        return installed ? nil : .localModelMissing(model)
    }

    public var message: String {
        switch self {
        case .missingAPIKey(let provider):
            return "她还没接上 AI，差一个 \(provider.title) 的密钥。也可以换一家："
        case .localNotRunning:
            return "她还没接上 AI。选一家来用，密钥只存在你这台电脑上："
        case .localModelMissing(let model):
            return "本地模型软件开着，但还没下载「\(model)」。下载它，或者换一家："
        }
    }
}

/// 把服务商的报错翻成普通人看得懂、知道下一步做什么的话
public enum QuickChatFailureAdvice {
    public static func http(status: Int, detail: String, baseURL: String, model: String) -> String {
        let provider = QuickChatProvider.detect(baseURL: baseURL)
        let text = detail.lowercased()
        func has(_ words: String...) -> Bool { words.contains { text.contains($0) } }

        // Gemini 密钥错时返回 400 而不是 401，只能看文字
        if status == 401 || has("api key not valid", "valid api key", "invalid_api_key", "api_key_invalid") {
            return "密钥不对或已经失效，请重新复制一份完整的粘贴进来"
        }
        if has("location is not supported", "unsupported_country", "country, region") {
            return "\(provider.title) 不支持你现在所在的地区，换一家试试"
        }
        if status == 402 || has("insufficient_quota", "insufficient balance", "credit balance") {
            return "账户里的额度用完了，去\(provider.title)官网充值后再试"
        }
        if status == 404 || has("model_not_found") {
            return provider == .local
                ? "本地还没有「\(model)」这个模型，先下载它或换个模型名"
                : "找不到「\(model)」这个模型，请检查模型名" + (provider == .custom ? "和接口地址" : "")
        }
        if status == 429 {
            return "用得太频繁，或者额度用完了。等一会儿再试，还不行就去官网看看额度"
        }
        if status == 403 {
            return "这个密钥没有使用权限，请到官网检查密钥设置"
        }
        if status >= 500 {
            return "对方的服务器出了点问题，过一会儿再试（\(status)）"
        }
        let clean = detail.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "对方拒绝了请求（\(status)）" : "对方拒绝了请求（\(status)）：\(clean.prefix(160))"
    }

    public static func network(code: URLError.Code?, detail: String, baseURL: String) -> String {
        let provider = QuickChatProvider.detect(baseURL: baseURL)
        if provider == .local {
            return "本地模型没在运行，先打开 Ollama 再试"
        }
        switch code {
        case .notConnectedToInternet, .networkConnectionLost:
            return "网络断了，检查一下电脑有没有联网"
        case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .secureConnectionFailed:
            return provider == .custom
                ? "连不上这个地址，请检查接口地址和网络"
                : "连不上 \(provider.title)，可能是你的网络访问不了它，可以换一家试试"
        default:
            return "网络出了问题：\(detail)"
        }
    }
}

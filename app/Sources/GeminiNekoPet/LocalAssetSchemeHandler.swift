import Foundation
import WebKit

/// 自定义本地资源协议处理器
/// - neko-live2d://app/...      -> live2d_web（PixiJS + Live2D）
/// - neko-live2d://local/...    -> Application Support/GeminiNekoPet/live2d
/// - neko-live2d://neko/...     -> neko_v2（2D 三阶素材）
/// - neko-live2d://vrmapp/...   -> vrm_web（Three.js + @pixiv/three-vrm）
/// - neko-live2d://vrmlocal/... -> Application Support/GeminiNekoPet/vrm
/// WHY-NOT: file:// 下 WebGL/ESM importmap/fetch 加载本地模型与任意用户目录会触发 CORS 或权限拦截；
/// 必须通过 WKURLSchemeHandler 提供严格防穿越的只读本地资源服务，并禁用缓存以便模型与皮肤一键热刷新。
final class Live2DSchemeHandler: NSObject, WKURLSchemeHandler {
    private let appWebRoot: URL?
    private let localLive2DRoot: URL
    private let nekoEvolutionRoot: URL?
    private let vrmWebRoot: URL?
    private let localVRMRoot: URL

    init(
        appWebRoot: URL?,
        localLive2DRoot: URL,
        nekoEvolutionRoot: URL?,
        vrmWebRoot: URL?,
        localVRMRoot: URL
    ) {
        self.appWebRoot = appWebRoot?.standardizedFileURL
        self.localLive2DRoot = localLive2DRoot.standardizedFileURL
        self.nekoEvolutionRoot = nekoEvolutionRoot?.standardizedFileURL
        self.vrmWebRoot = vrmWebRoot?.standardizedFileURL
        self.localVRMRoot = localVRMRoot.standardizedFileURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let host = url.host?.lowercased() else {
            finishWithError(urlSchemeTask, status: 400)
            return
        }

        let baseRoot: URL
        switch host {
        case "app":
            guard let appWebRoot else { finishWithError(urlSchemeTask, status: 404); return }
            baseRoot = appWebRoot
        case "local":
            baseRoot = localLive2DRoot
        case "neko":
            guard let nekoEvolutionRoot else { finishWithError(urlSchemeTask, status: 404); return }
            baseRoot = nekoEvolutionRoot
        case "vrmapp":
            guard let vrmWebRoot else { finishWithError(urlSchemeTask, status: 404); return }
            baseRoot = vrmWebRoot
        case "vrmlocal":
            baseRoot = localVRMRoot
        default:
            finishWithError(urlSchemeTask, status: 404)
            return
        }

        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawPath.isEmpty else {
            finishWithError(urlSchemeTask, status: 404)
            return
        }

        let resolvedBase = baseRoot.resolvingSymlinksInPath().standardizedFileURL
        let targetURL = baseRoot.appendingPathComponent(rawPath).resolvingSymlinksInPath().standardizedFileURL
        // 严格防路径穿越与符号链接逃逸（禁止 ../ 或软链逃逸到根目录外）
        let basePrefix = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : (resolvedBase.path + "/")
        guard targetURL.path.hasPrefix(basePrefix) || targetURL.path == resolvedBase.path else {
            finishWithError(urlSchemeTask, status: 403)
            return
        }

        guard FileManager.default.fileExists(atPath: targetURL.path),
              let data = try? Data(contentsOf: targetURL) else {
            finishWithError(urlSchemeTask, status: 404)
            return
        }

        let mime = Self.mimeType(for: targetURL.pathExtension.lowercased())
        let headers: [String: String] = [
            "Content-Type": mime,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store, no-cache, must-revalidate"
        ]
        if let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) {
            urlSchemeTask.didReceive(response)
            urlSchemeTask.didReceive(data)
            urlSchemeTask.didFinish()
        } else {
            finishWithError(urlSchemeTask, status: 500)
        }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        // 同步本地文件直读，无需额外取消逻辑
    }

    private func finishWithError(_ task: WKURLSchemeTask, status: Int) {
        guard let url = task.request.url,
              let response = HTTPURLResponse(
                url: url,
                statusCode: status,
                httpVersion: "HTTP/1.1",
                headerFields: ["Access-Control-Allow-Origin": "*"]
              ) else {
            task.didFailWithError(NSError(domain: "NekoWebGL", code: status))
            return
        }
        task.didReceive(response)
        task.didReceive(Data())
        task.didFinish()
    }

    private static func mimeType(for ext: String) -> String {
        switch ext {
        case "html", "htm": return "text/html; charset=utf-8"
        case "js", "mjs": return "application/javascript; charset=utf-8"
        case "json": return "application/json; charset=utf-8"
        case "png": return "image/png"
        case "jpg", "jpeg": return "image/jpeg"
        case "webp": return "image/webp"
        case "wasm": return "application/wasm"
        case "vrm", "glb", "vrma": return "model/gltf-binary"
        case "gltf": return "model/gltf+json"
        case "moc3", "moc", "mtn", "bin": return "application/octet-stream"
        default: return "application/octet-stream"
        }
    }
}

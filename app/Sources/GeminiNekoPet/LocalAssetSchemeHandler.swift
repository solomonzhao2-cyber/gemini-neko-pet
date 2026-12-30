import Foundation
import WebKit

/// 自定义本地资源协议处理器
/// - neko-live2d://vrmapp/...   -> vrm_web（Three.js + @pixiv/three-vrm）
/// - neko-live2d://vrmlocal/... -> 优先 Application Support/GeminiNekoPet/vrm，缺失回退直读安装包内 vrm_bundle
/// WHY-NOT: file:// 下 WebGL/ESM importmap/fetch 加载本地模型与任意用户目录会触发 CORS 或权限拦截；
/// 必须通过 WKURLSchemeHandler 提供严格防穿越的只读本地资源服务，并禁用 HTTP 缓存以便模型一键热刷新。
final class Live2DSchemeHandler: NSObject, WKURLSchemeHandler {
    private let vrmWebRoot: URL?
    private let localVRMRoot: URL
    private let bundledVRMRoot: URL?

    init(
        vrmWebRoot: URL?,
        localVRMRoot: URL,
        bundledVRMRoot: URL? = nil
    ) {
        self.vrmWebRoot = vrmWebRoot?.standardizedFileURL
        self.localVRMRoot = localVRMRoot.standardizedFileURL
        self.bundledVRMRoot = bundledVRMRoot?.standardizedFileURL
        super.init()
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        guard let url = urlSchemeTask.request.url,
              let host = url.host?.lowercased() else {
            finishWithError(urlSchemeTask, status: 400)
            return
        }

        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !rawPath.isEmpty else {
            finishWithError(urlSchemeTask, status: 404)
            return
        }

        let targetURL: URL
        switch host {
        case "vrmapp":
            guard let vrmWebRoot else { finishWithError(urlSchemeTask, status: 404); return }
            switch resolveSafeFile(rawPath: rawPath, in: vrmWebRoot) {
            case .found(let found): targetURL = found
            case .forbidden: finishWithError(urlSchemeTask, status: 403); return
            case .notFound: finishWithError(urlSchemeTask, status: 404); return
            }
        case "vrmlocal":
            switch resolveSafeFile(rawPath: rawPath, in: localVRMRoot) {
            case .found(let found):
                targetURL = found
            case .forbidden:
                // 路径穿越或软链逃逸立即 403，绝不回退查内置目录
                finishWithError(urlSchemeTask, status: 403)
                return
            case .notFound:
                guard let bundledVRMRoot else {
                    finishWithError(urlSchemeTask, status: 404)
                    return
                }
                switch resolveSafeFile(rawPath: rawPath, in: bundledVRMRoot) {
                case .found(let bundledFound): targetURL = bundledFound
                case .forbidden: finishWithError(urlSchemeTask, status: 403); return
                case .notFound: finishWithError(urlSchemeTask, status: 404); return
                }
            }
        default:
            finishWithError(urlSchemeTask, status: 404)
            return
        }

        guard let data = try? Data(contentsOf: targetURL) else {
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

    private enum SafeFileLookup {
        case found(URL)
        case notFound
        case forbidden
    }

    /// 严格防 ../ 与软链接逃逸的安全只读路径解析
    private func resolveSafeFile(rawPath: String, in baseRoot: URL) -> SafeFileLookup {
        let resolvedBase = baseRoot.resolvingSymlinksInPath().standardizedFileURL
        let targetURL = baseRoot.appendingPathComponent(rawPath).resolvingSymlinksInPath().standardizedFileURL
        let basePrefix = resolvedBase.path.hasSuffix("/") ? resolvedBase.path : (resolvedBase.path + "/")
        guard targetURL.path.hasPrefix(basePrefix) || targetURL.path == resolvedBase.path else {
            return .forbidden
        }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: targetURL.path, isDirectory: &isDir), !isDir.boolValue else {
            return .notFound
        }
        return .found(targetURL)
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

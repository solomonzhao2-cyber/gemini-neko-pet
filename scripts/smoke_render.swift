#!/usr/bin/env swift
// 渲染层冒烟回归门禁（由 ./scripts/check.sh --render 触发）
// 校验项：
// 1) 3D VRM 4 连切零叠模（avatarChildCount == 2：仅 1 个全息键盘 + 1 个 VRM）
// 2) thinking 态持续 2.0s 头部四元数稳固不累乘（两刻夹角 < 20°）
// 3) 3D 休眠停帧（setPowerSuspended(true) -> false）无异常恢复
// 4) 外部 Live2D 连切零叠模（stageChildCount == 2：仅 1 个 fxLayer + 1 个模型）且休眠停帧 isStopped == true
// 若本地缺失对应模型素材，显式输出 SKIP 而不误报失败。

import AppKit
import Foundation
import WebKit

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let vrmWebRoot = rootDir.appendingPathComponent("assets/vrm_web")
let live2DWebRoot = rootDir.appendingPathComponent("assets/live2d_web")
let appSupport = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/GeminiNekoPet")
let localVRMRoot = appSupport.appendingPathComponent("vrm")
let localLive2DRoot = appSupport.appendingPathComponent("live2d")

final class SmokeSchemeHandler: NSObject, WKURLSchemeHandler {
    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url, let host = url.host?.lowercased() else {
            task.didFailWithError(NSError(domain: "Smoke", code: 400))
            return
        }
        let base: URL
        switch host {
        case "vrmapp": base = vrmWebRoot
        case "vrmlocal": base = localVRMRoot
        case "app": base = live2DWebRoot
        case "local": base = localLive2DRoot
        default:
            finishStatus(task, url: url, status: 404)
            return
        }
        let rawPath = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let target = base.appendingPathComponent(rawPath).standardizedFileURL
        guard let data = try? Data(contentsOf: target) else {
            finishStatus(task, url: url, status: 404)
            return
        }
        let mime: String
        switch target.pathExtension.lowercased() {
        case "html": mime = "text/html; charset=utf-8"
        case "js", "mjs": mime = "application/javascript; charset=utf-8"
        case "json": mime = "application/json; charset=utf-8"
        case "png": mime = "image/png"
        case "jpg", "jpeg": mime = "image/jpeg"
        case "vrm", "vrma", "glb": mime = "model/gltf-binary"
        default: mime = "application/octet-stream"
        }
        let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": mime,
            "Content-Length": "\(data.count)",
            "Access-Control-Allow-Origin": "*",
            "Cache-Control": "no-store"
        ])!
        task.didReceive(resp)
        task.didReceive(data)
        task.didFinish()
    }
    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
    private func finishStatus(_ task: WKURLSchemeTask, url: URL, status: Int) {
        let resp = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Access-Control-Allow-Origin": "*"])!
        task.didReceive(resp); task.didReceive(Data()); task.didFinish()
    }
}

func quatAngleDeg(_ a: [Double], _ b: [Double]) -> Double {
    guard a.count == 4, b.count == 4 else { return 999 }
    let dot = abs(a[0]*b[0] + a[1]*b[1] + a[2]*b[2] + a[3]*b[3])
    let clamped = min(1.0, max(-1.0, dot))
    return 2.0 * acos(clamped) * 180.0 / .pi
}

@MainActor
final class SmokeRunner: NSObject, WKScriptMessageHandler {
    var window: NSWindow!
    var webView: WKWebView!
    var phase = "vrm"
    var vrmLoadedCount = 0
    var vrmPostLoadChecked = false
    var live2DLoadedCount = 0
    var jsErrors: [String] = []
    var failed = false

    func fail(_ msg: String) {
        fputs("[smoke_render] FAIL: \(msg)\n", stderr)
        failed = true
        finish()
    }

    func finish() {
        exit(failed ? 1 : 0)
    }

    func start() {
        let cfg = WKWebViewConfiguration()
        cfg.setURLSchemeHandler(SmokeSchemeHandler(), forURLScheme: "neko-live2d")
        cfg.userContentController.add(self, name: "nekoLive2D")
        let errScript = WKUserScript(source: """
        window.addEventListener('error', (e) => {
          window.webkit.messageHandlers.nekoLive2D.postMessage({ type: 'jsError', msg: String(e.message) + ' @ ' + e.filename + ':' + e.lineno });
        });
        window.addEventListener('unhandledrejection', (e) => {
          window.webkit.messageHandlers.nekoLive2D.postMessage({ type: 'jsError', msg: 'rejection: ' + String(e.reason) });
        });
        """, injectionTime: .atDocumentStart, forMainFrameOnly: true)
        cfg.userContentController.addUserScript(errScript)

        // 挂载可见悬浮小窗确保 WebKit 正常驱动 requestAnimationFrame
        let rect = NSRect(x: 40, y: 40, width: 256, height: 314)
        window = NSWindow(contentRect: rect, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.level = .floating
        window.alphaValue = 0.02
        window.collectionBehavior = [.canJoinAllSpaces]
        webView = WKWebView(frame: NSRect(origin: .zero, size: rect.size), configuration: cfg)
        window.contentView = webView
        window.orderFrontRegardless()

        DispatchQueue.main.asyncAfter(deadline: .now() + 28.0) { [weak self] in
            self?.fail("渲染冒烟超时 (28s)")
        }

        startVRMPhase()
    }

    func availableVRMFiles() -> [String] {
        let dir = localVRMRoot.appendingPathComponent("models")
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        return items.filter { $0.lowercased().hasSuffix(".vrm") }.sorted()
    }

    func startVRMPhase() {
        let vrms = availableVRMFiles()
        if vrms.isEmpty {
            print("[smoke_render] SKIP 3D VRM（本地未放置 .vrm 模型）")
            startLive2DPhase()
            return
        }
        phase = "vrm"
        webView.load(URLRequest(url: URL(string: "neko-live2d://vrmapp/index.html")!))
    }

    func startLive2DPhase() {
        let corePath = localLive2DRoot.appendingPathComponent("runtime/live2dcubismcore.min.js").path
        let modelsDir = localLive2DRoot.appendingPathComponent("models")
        var modelPaths: [String] = []
        if let enumerator = FileManager.default.enumerator(at: modelsDir, includingPropertiesForKeys: nil) {
            for case let fileURL as URL in enumerator where fileURL.lastPathComponent.hasSuffix(".model3.json") {
                let rel = fileURL.path.replacingOccurrences(of: modelsDir.path + "/", with: "")
                modelPaths.append(rel)
            }
        }
        modelPaths.sort()
        if !FileManager.default.fileExists(atPath: corePath) || modelPaths.isEmpty {
            print("[smoke_render] SKIP Live2D（本地缺少 Cubism4 Core 或 .model3.json 模型）")
            if !jsErrors.isEmpty {
                fail("JS 运行异常: \(jsErrors.joined(separator: "; "))")
            }
            print("[smoke_render] PASS 全部可用渲染冒烟校验通过！")
            finish()
            return
        }
        phase = "live2d"
        webView.load(URLRequest(url: URL(string: "neko-live2d://app/index.html")!))
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any], let type = dict["type"] as? String else { return }
        if type == "jsError" {
            let msg = dict["msg"] as? String ?? "unknown"
            jsErrors.append(msg)
            fputs("[smoke_render] JS_ERR: \(msg)\n", stderr)
            return
        }

        if phase == "vrm" && type == "ready" {
            let vrms = availableVRMFiles()
            let pickA = vrms.first!
            let pickB = vrms.last!
            let seq = [pickA, pickB, pickA, pickB]
            for (i, file) in seq.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.02) { [weak self] in
                    self?.webView.evaluateJavaScript(
                        "window.nekoBridge.loadVRM('neko-live2d://vrmlocal/models/\(file)', false, { chibiHead: false, showStarClip: true, qualityMode: 'balanced' });",
                        completionHandler: nil
                    )
                }
            }
        } else if phase == "vrm" && type == "vrmLoaded" {
            vrmLoadedCount += 1
            guard !vrmPostLoadChecked else { return }
            vrmPostLoadChecked = true
            // 收到首帧加载后留 0.8s 观察是否有过期竞态回调叠模，随后跑完整姿态与动捕校验
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                guard let self else { return }
                if self.vrmLoadedCount != 1 {
                    self.fail("3D 4 连切应仅触发 1 次 vrmLoaded，实际: \(self.vrmLoadedCount)")
                    return
                }
                self.webView.evaluateJavaScript("window.nekoBridge.setMood('thinking'); window.nekoBridge.lookAt(0.65, 0.7); window.nekoBridge.getDebugState();") { val, err in
                    guard err == nil, let st = val as? [String: Any], let cnt = st["avatarChildCount"] as? Int else {
                        self.fail("读取 3D debugState 失败: \(String(describing: err))")
                        return
                    }
                    if cnt != 2 {
                        self.fail("3D 发生模型重叠！avatarChildCount=\(cnt)（预期 2）")
                        return
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                        self.webView.evaluateJavaScript("window.nekoBridge.getDebugState().headQuat") { q1Val, _ in
                            let q1 = (q1Val as? [Double]) ?? []
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                self.webView.evaluateJavaScript("window.nekoBridge.getDebugState().headQuat") { q2Val, _ in
                                    let q2 = (q2Val as? [Double]) ?? []
                                    let deltaDeg = quatAngleDeg(q1, q2)
                                    if deltaDeg > 20.0 {
                                        self.fail(String(format: "3D thinking 态 2s 头部异常旋转 %.1f°（疑似累乘拧头）", deltaDeg))
                                        return
                                    }
                                    // 校验系统休眠挂起、恢复及 P4 核心运动态（crouch / jumpAnticipation / sitEnter / walk）实帧零异常
                                    self.webView.evaluateJavaScript("window.nekoBridge.setPowerSuspended(true); window.nekoBridge.getDebugState().isPowerSuspended") { suspVal, _ in
                                        guard (suspVal as? Bool) == true else {
                                            self.fail("3D setPowerSuspended(true) 未生效")
                                            return
                                        }
                                        self.webView.evaluateJavaScript("window.nekoBridge.setPowerSuspended(false); window.nekoBridge.setMood('idle'); window.nekoBridge.setLocomotion('crouch', 0.0);") { _, _ in
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                                self.webView.evaluateJavaScript("window.nekoBridge.setLocomotion('jumpAnticipation', 0.0);") { _, _ in
                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                                        self.webView.evaluateJavaScript("window.nekoBridge.setLocomotion('stretch', 0.0);") { _, _ in
                                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                                                self.webView.evaluateJavaScript("window.nekoBridge.setLocomotion('loungeSit', 0.0);") { _, _ in
                                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.50) {
                                                                        self.webView.evaluateJavaScript("window.nekoBridge.setLocomotion('loungeNap', 0.0); window.nekoBridge.getDebugState()") { loungeVal, _ in
                                                                            guard let loungeDict = loungeVal as? [String: Any],
                                                                                  (loungeDict["isSofaVisible"] as? Bool) == true,
                                                                                  (loungeDict["locomotionState"] as? String) == "loungeNap" else {
                                                                                self.fail("3D P5 口袋沙发 loungeSit/loungeNap 校验失败: \(String(describing: loungeVal))")
                                                                                return
                                                                            }
                                                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                                                                self.webView.evaluateJavaScript("window.nekoBridge.setDisplayMode('cozy_room'); window.nekoBridge.setRoomSnapshot({seq:2,anchor:'desk',fromAnchor:'sofa',activity:'desk_coding',startedAtUnixMs:Date.now()-4000,walkDurationSec:2.0,weather:'night',resolvedWeather:'night',cameraPreset:'smart_follow',lampOn:true,hasUnreadLetter:true,celebrateInPlace:false});") { _, _ in
                                                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                                                                        self.webView.evaluateJavaScript("window.nekoBridge.getDebugState()") { roomVal, _ in
                                                                                            guard let roomDebug = roomVal as? [String: Any],
                                                                                                  let roomInfo = roomDebug["room"] as? [String: Any],
                                                                                                  (roomInfo["enabled"] as? Bool) == true,
                                                                                                  (roomInfo["anchor"] as? String) == "desk" else {
                                                                                                self.fail("3D P6 小房间模式实帧校验失败: \(String(describing: roomVal))")
                                                                                                return
                                                                                            }
                                                                                            self.webView.evaluateJavaScript("window.nekoBridge.setDisplayMode('desktop_float'); window.nekoBridge.setLocomotion('walk', 1.0); window.nekoBridge.getDebugState()") { wakeVal, _ in
                                                                                                guard let wakeDict = wakeVal as? [String: Any],
                                                                                                      (wakeDict["isPowerSuspended"] as? Bool) == false,
                                                                                                      (wakeDict["locomotionState"] as? String) == "walk" else {
                                                                                                    self.fail("3D 休眠恢复或 setLocomotion('walk') 校验失败")
                                                                                                    return
                                                                                                }
                                                                                                if !self.jsErrors.isEmpty {
                                                                                                    self.fail("3D 运动态实帧出现 JS 异常: \(self.jsErrors.joined(separator: "; "))")
                                                                                                    return
                                                                                                }
                                                                                                let activeClip = (wakeDict["activeVrmaKey"] as? String) ?? "none"
                                                                                                print(String(format: "[smoke_render] PASS 3D VRM (4连切零叠模, thinking 2s 抖动 %.2f° < 20°, 休眠唤醒正常, P6小房间desk_coding+切回透明walk零报错, clip=%@)", deltaDeg, activeClip))
                                                                                                self.startLive2DPhase()
                                                                                            }
                                                                                        }
                                                                                    }
                                                                                }
                                                                            }
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        } else if phase == "live2d" && type == "ready" {
            let modelsDir = localLive2DRoot.appendingPathComponent("models")
            var modelPaths: [String] = []
            if let enumerator = FileManager.default.enumerator(at: modelsDir, includingPropertiesForKeys: nil) {
                for case let fileURL as URL in enumerator where fileURL.lastPathComponent.hasSuffix(".model3.json") {
                    modelPaths.append(fileURL.path.replacingOccurrences(of: modelsDir.path + "/", with: ""))
                }
            }
            modelPaths.sort()
            let mA = modelPaths.first!
            let mB = modelPaths.last!
            for (i, rel) in [mA, mB].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.02) { [weak self] in
                    self?.webView.evaluateJavaScript("window.nekoBridge.loadModel('neko-live2d://local/models/\(rel)', false);", completionHandler: nil)
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
                guard let self else { return }
                if self.live2DLoadedCount != 1 {
                    self.fail("Live2D 2 连切应仅触发 1 次 modelLoaded，实际: \(self.live2DLoadedCount)")
                    return
                }
                self.webView.evaluateJavaScript("window.nekoBridge.getDebugState()") { val, err in
                    guard err == nil, let st = val as? [String: Any], let cnt = st["stageChildCount"] as? Int else {
                        self.fail("读取 Live2D debugState 失败")
                        return
                    }
                    if cnt != 3 {
                        self.fail("Live2D 发生叠模！stageChildCount=\(cnt)（预期 3：shadowSprite + 1模型 + fxLayer）")
                        return
                    }
                    self.webView.evaluateJavaScript("window.nekoBridge.setPowerSuspended(true); window.nekoBridge.getDebugState().isStopped") { stopVal, _ in
                        guard (stopVal as? Bool) == true else {
                            self.fail("Live2D 休眠未停止 ticker（isStopped != true）")
                            return
                        }
                        if !self.jsErrors.isEmpty {
                            self.fail("JS 运行异常: \(self.jsErrors.joined(separator: "; "))")
                            return
                        }
                        print("[smoke_render] PASS Live2D (2连切零叠模, 休眠 ticker.stop() 生效)")
                        print("[smoke_render] PASS 全部渲染冒烟校验通过！")
                        self.finish()
                    }
                }
            }
        } else if phase == "live2d" && type == "modelLoaded" {
            live2DLoadedCount += 1
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let runner = SmokeRunner()
    runner.start()
    app.run()
}

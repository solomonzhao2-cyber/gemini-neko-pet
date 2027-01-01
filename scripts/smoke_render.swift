#!/usr/bin/env swift
// 渲染层冒烟回归门禁（由 ./scripts/check.sh --render 触发）
// 校验项：
// 1) 3D VRM 4 连切零叠模（avatarChildCount == 2：仅 1 个全息键盘 + 1 个 VRM）
// 2) thinking 态持续 2.0s 头部四元数稳固不累乘（两刻夹角 < 20°）
// 3) 3D 休眠停帧（setPowerSuspended(true) -> false）无异常恢复
// 若本地缺失对应模型素材，显式输出 SKIP 而不误报失败。

import AppKit
import Foundation
import WebKit

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let vrmWebRoot = rootDir.appendingPathComponent("assets/vrm_web")
let appSupport = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/GeminiNekoPet")
let localVRMRoot = appSupport.appendingPathComponent("vrm")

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
    var vrmLoadedCount = 0
    var vrmPostLoadChecked = false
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

        DispatchQueue.main.asyncAfter(deadline: .now() + 35.0) { [weak self] in
            self?.fail("渲染冒烟超时 (35s)")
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
            finish()
            return
        }
        webView.load(URLRequest(url: URL(string: "neko-live2d://vrmapp/index.html")!))
    }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let dict = message.body as? [String: Any], let type = dict["type"] as? String else { return }
        if type == "jsError" || type == "error" {
            let msg = (dict["msg"] as? String) ?? (dict["error"] as? String) ?? "unknown"
            jsErrors.append(msg)
            fputs("[smoke_render] JS_ERR(\(type)): \(msg)\n", stderr)
            return
        }

        if type == "ready" {
            let vrms = availableVRMFiles()
            let pickA = vrms.first!
            let pickB = vrms.last!
            // 优先让字母序居中的 deepseek_whale.vrm 成为主检目标，防止只覆盖首尾两个模型形成盲区
            let primaryTarget = vrms.contains("deepseek_whale.vrm") ? "deepseek_whale.vrm" : pickB
            let seq = [pickA, pickB, pickA, primaryTarget]
            for (i, file) in seq.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.02) { [weak self] in
                    self?.webView.evaluateJavaScript(
                        "window.nekoBridge.loadVRM('neko-live2d://vrmlocal/models/\(file)', false, { qualityMode: 'balanced' });",
                        completionHandler: nil
                    )
                }
            }
        } else if type == "vrmLoaded" {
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
                                                                                self.webView.evaluateJavaScript("window.nekoBridge.setDisplayMode('cozy_room'); window.nekoBridge.setRoomSnapshot({seq:2,roomScene:'living_room',anchor:'desk',fromAnchor:'sofa',activity:'desk_coding',startedAtUnixMs:Date.now()-4000,walkDurationSec:2.0,weather:'day',resolvedWeather:'day',cameraPreset:'smart_follow',lampOn:true,celebrateInPlace:false}); window.nekoBridge.renderRoomNow();") { _, _ in
                                                                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                                                                        self.webView.evaluateJavaScript("window.nekoBridge.getDebugState()") { roomVal, _ in
                                                                                            guard let roomDebug = roomVal as? [String: Any],
                                                                                                  let roomInfo = roomDebug["room"] as? [String: Any],
                                                                                                  (roomInfo["enabled"] as? Bool) == true,
                                                                                                  (roomInfo["anchor"] as? String) == "desk",
                                                                                                  (roomInfo["bedroomBuilt"] as? Bool) == false else {
                                                                                                self.fail("3D P6 客厅懒构建与 renderRoomNow 实帧校验失败: \(String(describing: roomVal))")
                                                                                                return
                                                                                            }
                                                                                            // 校验进行中的步行插值（真实触发 samplePolyline / lerpAngle / rainy_night）+ 运镜/特写/点击交互零异常
                                                                                            self.webView.evaluateJavaScript("window.nekoBridge.setRoomSnapshot({seq:3,roomScene:'living_room',anchor:'sofa',fromAnchor:'desk',activity:'sofa_sit',startedAtUnixMs:Date.now()-350,walkDurationSec:2.0,sitExitDurationSec:0.25,sitEnterDurationSec:0.25,weather:'rainy_night',resolvedWeather:'rainy_night',cameraPreset:'smart_follow',lampOn:true,celebrateInPlace:false}); window.nekoBridge.roomOrbitDelta(12, -4); window.nekoBridge.roomZoomDelta(0.1); window.nekoBridge.setRoomCloseUp(true); window.nekoBridge.roomTap(0.5, 0.5); window.nekoBridge.renderRoomNow();") { _, _ in
                                                                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                                                                                                    self.webView.evaluateJavaScript("window.nekoBridge.setRoomCloseUp(false); window.nekoBridge.validateAllRoomWalkPaths().length") { violVal, _ in
                                                                                                        if let vCount = violVal as? Int, vCount > 0 {
                                                                                                            self.fail("3D 客厅/卧室寻路路径存在 \(vCount) 处家具碰撞！")
                                                                                                            return
                                                                                                        }
                                                                                                        self.webView.evaluateJavaScript("window.nekoBridge.setRoomSnapshot({seq:4,roomScene:'bedroom',anchor:'sofa',fromAnchor:'sofa',activity:'sofa_nap',startedAtUnixMs:Date.now()-1000,walkDurationSec:0,weather:'sunset',resolvedWeather:'sunset',cameraPreset:'smart_follow',lampOn:true}); window.nekoBridge.renderRoomNow(); window.nekoBridge.getDebugState()") { bedVal, _ in
                                                                                                            guard let bedDebug = bedVal as? [String: Any],
                                                                                                                  let bedRoom = bedDebug["room"] as? [String: Any],
                                                                                                                  (bedRoom["roomScene"] as? String) == "bedroom",
                                                                                                                  (bedRoom["bedroomBuilt"] as? Bool) == true else {
                                                                                                                self.fail("3D 卧室懒构建与切房间校验失败: \(String(describing: bedVal))")
                                                                                                                return
                                                                                                            }
                                                                                                            // 卧室睡眠流程进行中切回另一模型，验证 onVrmDisposed 干净终止睡眠且零 JS 异常、零叠模
                                                                                                            let vrmsNow = self.availableVRMFiles()
                                                                                                            let swapFile = vrmsNow.first { $0 != "deepseek_whale.vrm" } ?? vrmsNow.first!
                                                                                                            self.webView.evaluateJavaScript("window.nekoBridge.loadVRM('neko-live2d://vrmlocal/models/\(swapFile)', false, { qualityMode: 'balanced' });") { _, _ in
                                                                                                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                                                                                                                    self.webView.evaluateJavaScript("window.nekoBridge.setDisplayMode('desktop_float'); window.nekoBridge.setLocomotion('walk', 1.0); window.nekoBridge.getDebugState()") { wakeVal, _ in
                                                                                                                        guard let wakeDict = wakeVal as? [String: Any],
                                                                                                                              (wakeDict["avatarChildCount"] as? Int) == 2,
                                                                                                                              (wakeDict["isPowerSuspended"] as? Bool) == false,
                                                                                                                              (wakeDict["locomotionState"] as? String) == "walk" else {
                                                                                                                            self.fail("3D 卧室入睡切模、休眠恢复或 setLocomotion('walk') 校验失败: \(String(describing: wakeVal))")
                                                                                                                            return
                                                                                                                        }
                                                                                                                        if !self.jsErrors.isEmpty {
                                                                                                                            self.fail("3D 运动态/小房间/卧室入睡切模实帧出现 JS 异常: \(self.jsErrors.joined(separator: "; "))")
                                                                                                                            return
                                                                                                                        }
                                                                                                                        let activeClip = (wakeDict["activeVrmaKey"] as? String) ?? "none"
                                                                                                                        print(String(format: "[smoke_render] PASS 3D VRM (4连切零叠模, thinking 2s 抖动 %.2f° < 20°, 步行插值+交互+客厅/卧室寻路0碰撞, 卧室入睡切模+休眠唤醒+透明walk零报错, clip=%@)", deltaDeg, activeClip))
                                                                                                                        print("[smoke_render] PASS 全部渲染冒烟校验通过！")
                                                                                                                        self.finish()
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
                                }
                            }
                        }
                    }
                }
            }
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

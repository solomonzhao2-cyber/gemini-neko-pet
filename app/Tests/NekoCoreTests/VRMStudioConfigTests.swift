import Foundation
import Testing
@testable import NekoCore

@Suite("VRMStudioConfig 3D 影棚配置与兼容测试")
struct VRMStudioConfigTests {
    @Test("逐字段向后兼容解码：缺失字段、越界数值、未知预设与非法色值自动安全回退")
    func backwardCompatibleDecodeWithPartialAndInvalidFields() throws {
        let json = """
        {
          "cameraYawDeg": 540.0,
          "cameraPitchDeg": 99.0,
          "cameraZoom": 0.1,
          "lightingPreset": "unknown_future_preset",
          "keyLightAzimuthDeg": -45.0,
          "keyLightIntensity": 9.9,
          "rimLightHex": "not-a-color"
        }
        """
        let decoded = try JSONDecoder().decode(VRMStudioConfig.self, from: Data(json.utf8))
        #expect(abs(decoded.cameraYawDeg - (-180.0)) < 0.001)
        #expect(abs(decoded.cameraPitchDeg - VRMStudioConfig.maxCameraPitchDeg) < 0.001)
        #expect(abs(decoded.cameraZoom - VRMStudioConfig.minCameraZoom) < 0.001)
        #expect(decoded.lightingPreset == .studio)
        #expect(abs(decoded.keyLightAzimuthDeg - 315.0) < 0.001)
        #expect(abs(decoded.keyLightIntensity - VRMStudioConfig.maxKeyLightIntensity) < 0.001)
        #expect(decoded.rimLightHex == "#B8C8FF")
        #expect(decoded.cameraRelativeLighting == true)
        #expect(decoded.autoFollowSystemAppearance == false)
    }

    @Test("老版本 config.json 缺少 vrmStudio 且含废弃 growthXP 时保留有效持久化数据")
    func legacyAppConfigWithoutVRMStudioPreservesFields() throws {
        let legacyJSON = """
        {
          "growthXP": 288,
          "renderMode": "vrm",
          "petScale": 1.15
        }
        """
        let cfg = try JSONDecoder().decode(AppConfig.self, from: Data(legacyJSON.utf8))
        #expect(abs(cfg.petScale - 1.15) < 0.001)
        #expect(cfg.renderMode == .vrm)
        #expect(cfg.vrmStudio == .default)
    }

    @Test("应用打光预设保留镜头角度，且跟随系统明暗不篡改持久化自定义参数")
    func presetApplicationPreservesCameraAndFollowSystemAppearance() {
        var studio = VRMStudioConfig(
            cameraYawDeg: 45,
            cameraPitchDeg: 10,
            cameraZoom: 0.8,
            cameraRelativeLighting: false,
            autoFollowSystemAppearance: true
        )
        studio = studio.applyingPreset(.cyber)
        #expect(studio.lightingPreset == .cyber)
        #expect(abs(studio.cameraYawDeg - 45) < 0.001)
        #expect(abs(studio.cameraZoom - 0.8) < 0.001)
        #expect(studio.cameraRelativeLighting == false)
        #expect(studio.rimLightHex == "#FF6CE2")

        let lightMode = studio.resolvedForRendering(isSystemDark: false)
        #expect(lightMode.lightingPreset == .morning)
        #expect(abs(lightMode.cameraYawDeg - 45) < 0.001)

        let darkMode = studio.resolvedForRendering(isSystemDark: true)
        #expect(darkMode.lightingPreset == .studio)
        // 不污染原持久化的预设与自定义值
        #expect(studio.lightingPreset == .cyber)
    }

    @Test("镜头 360° 水平环绕归一、俯仰/焦距夹紧与复位正面保留灯光方案")
    func orbitWrapZoomClampAndResetCamera() {
        let base = VRMStudioConfig.default
        let orbited = base.orbiting(deltaYawDeg: 200, deltaPitchDeg: 50)
        #expect(abs(orbited.cameraYawDeg - (-160.0)) < 0.001)
        #expect(abs(orbited.cameraPitchDeg - VRMStudioConfig.maxCameraPitchDeg) < 0.001)

        let zoomed = orbited.zooming(delta: -2.0)
        #expect(abs(zoomed.cameraZoom - VRMStudioConfig.minCameraZoom) < 0.001)
        #expect(zoomed.hasCustomCamera == true)

        let reset = zoomed.applyingPreset(.sunset).resettingCamera()
        #expect(reset.hasCustomCamera == false)
        #expect(reset.lightingPreset == .sunset)
    }

    @Test("桥接 JSON 输出包含完整打光与坐标系字段")
    func bridgeJSONOutputContainsRequiredKeys() throws {
        let json = VRMStudioConfig.default.applyingPreset(.sunset).toBridgeJSONString(isSystemDark: true)
        let obj = try #require(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(obj["lightingPreset"] as? String == "sunset")
        #expect(obj["keyLightHex"] as? String == "#FFC994")
        #expect(obj["cameraRelativeLighting"] as? Bool == true)
    }
}

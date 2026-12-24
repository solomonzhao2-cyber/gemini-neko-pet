import AppKit
import NekoCore
import SwiftUI

/// 3D 影棚设置卡（自由旋转灯触控打光盘 + 5 套影棚预设 + 系统明暗跟随 + 360° 镜头滑块）
/// 严格遵循纯 CLT 无 SwiftUIMacros 规范：零 @State / @FocusState / @Entry，全部状态归口 @Bindable SettingsViewModel。
struct VRMStudioSettingsCard: View {
    @Bindable var viewModel: SettingsViewModel
    let callbacks: SettingsCallbacks

    @Environment(\.colorScheme) private var colorScheme

    private var studio: VRMStudioConfig { viewModel.draftVRMStudio }
    private var isVRMMode: Bool { viewModel.config.renderMode == .vrm }

    var body: some View {
        SettingsSectionCard(title: "3D 影棚 · 自由旋转灯与镜头") {
            if !isVRMMode {
                HStack(spacing: 8) {
                    Image(systemName: "light.recessed")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(NekoTheme.accent(for: colorScheme))
                    Text("当前非 3D VRM 模式，切至 3D VRM 即可实时预览旋转打光与 360° 镜头")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    NekoSubtleButton(title: "切至 3D", systemImage: "cube.transparent") {
                        callbacks.onSelectRenderMode(.vrm)
                    }
                }
                .padding(.vertical, 2)
            }

            // 1. 顶部 5 套影棚氛围预设 + 状态徽标
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("打光氛围预设")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    if studio.autoFollowSystemAppearance {
                        Text("跟随系统明暗中")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(NekoTheme.accentBright(for: colorScheme))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(NekoTheme.accentSoftFill(for: colorScheme)))
                    } else if studio.lightingPreset == .custom {
                        Text("自定义")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(NekoTheme.subtleButtonFill(for: colorScheme)))
                    }
                    Spacer()
                    NekoSubtleButton(
                        title: "恢复默认",
                        isDisabled: studio == .default
                    ) {
                        viewModel.draftVRMStudio = .default
                        callbacks.onCommitVRMStudio(.default)
                    }
                }

                HStack(spacing: 6) {
                    ForEach(VRMStudioLightingPreset.selectablePresets) { preset in
                        let selected = !studio.autoFollowSystemAppearance && studio.lightingPreset == preset
                        Button {
                            var next = studio.applyingPreset(preset)
                            next.autoFollowSystemAppearance = false
                            viewModel.draftVRMStudio = next
                            callbacks.onCommitVRMStudio(next)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: preset.systemImage)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(selected ? NekoTheme.accentBright(for: colorScheme) : .secondary)
                                Text(preset.displayName)
                                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                                    .foregroundStyle(selected ? .primary : .secondary)
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .fill(selected ? NekoTheme.accentSoftFill(for: colorScheme) : NekoTheme.subtleButtonFill(for: colorScheme))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                    .stroke(
                                        selected ? NekoTheme.accentBorder(for: colorScheme) : NekoTheme.cardBorder(for: colorScheme),
                                        lineWidth: selected ? 1.1 : 0.8
                                    )
                            )
                        }
                        .buttonStyle(NekoPressButtonStyle(scale: 0.97))
                    }
                }
            }

            NekoFormDivider()

            // 2. 自由旋转灯：左 2D 球面触控打光盘 + 右亮度/轮廓光色/坐标选项
            HStack(alignment: .center, spacing: 14) {
                LightOrbitPadView(
                    azimuthDeg: studio.keyLightAzimuthDeg,
                    elevationDeg: studio.keyLightElevationDeg,
                    lightHex: studio.keyLightHex,
                    onDragChanged: { az, el in
                        var next = viewModel.draftVRMStudio
                        next.lightingPreset = .custom
                        next.autoFollowSystemAppearance = false
                        next.keyLightAzimuthDeg = az
                        next.keyLightElevationDeg = el
                        viewModel.draftVRMStudio = next
                        callbacks.onPreviewVRMStudio(next)
                    },
                    onDragEnded: {
                        callbacks.onCommitVRMStudio(viewModel.draftVRMStudio)
                    }
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("主光方向")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("方位 \(Int(studio.keyLightAzimuthDeg.rounded()))° · 仰角 \(Int(studio.keyLightElevationDeg.rounded()))°")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    studioSliderRow(
                        label: "主光亮度",
                        valueText: String(format: "%.2f", studio.keyLightIntensity),
                        value: Binding(
                            get: { viewModel.draftVRMStudio.keyLightIntensity },
                            set: { val in
                                var next = viewModel.draftVRMStudio
                                next.lightingPreset = .custom
                                next.autoFollowSystemAppearance = false
                                next.keyLightIntensity = val
                                viewModel.draftVRMStudio = next
                                callbacks.onPreviewVRMStudio(next)
                            }
                        ),
                        range: VRMStudioConfig.minKeyLightIntensity...VRMStudioConfig.maxKeyLightIntensity
                    )

                    studioSliderRow(
                        label: "轮廓背光",
                        valueText: String(format: "%.2f", studio.rimLightIntensity),
                        value: Binding(
                            get: { viewModel.draftVRMStudio.rimLightIntensity },
                            set: { val in
                                var next = viewModel.draftVRMStudio
                                next.lightingPreset = .custom
                                next.autoFollowSystemAppearance = false
                                next.rimLightIntensity = val
                                viewModel.draftVRMStudio = next
                                callbacks.onPreviewVRMStudio(next)
                            }
                        ),
                        range: VRMStudioConfig.minRimLightIntensity...VRMStudioConfig.maxRimLightIntensity
                    )

                    HStack(spacing: 6) {
                        Text("背光色")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        ForEach(VRMStudioRimColorOption.palette) { option in
                            let isPicked = studio.rimLightHex.uppercased() == option.hex.uppercased()
                            Button {
                                var next = viewModel.draftVRMStudio
                                next.lightingPreset = .custom
                                next.autoFollowSystemAppearance = false
                                next.rimLightHex = option.hex
                                viewModel.draftVRMStudio = next
                                callbacks.onCommitVRMStudio(next)
                            } label: {
                                Circle()
                                    .fill(Self.color(fromHex: option.hex))
                                    .frame(width: 16, height: 16)
                                    .overlay(
                                        Circle()
                                            .stroke(isPicked ? Color.white : Color.primary.opacity(0.22), lineWidth: isPicked ? 2.0 : 0.8)
                                    )
                                    .shadow(color: isPicked ? Self.color(fromHex: option.hex).opacity(0.65) : .clear, radius: 3)
                            }
                            .buttonStyle(.plain)
                            .help("轮廓背光：\(option.name)")
                            .accessibilityLabel("轮廓背光色：\(option.name)")
                        }
                    }

                    HStack(spacing: 12) {
                        Toggle("相对相机打光", isOn: Binding(
                            get: { viewModel.draftVRMStudio.cameraRelativeLighting },
                            set: { val in
                                var next = viewModel.draftVRMStudio
                                next.cameraRelativeLighting = val
                                viewModel.draftVRMStudio = next
                                callbacks.onCommitVRMStudio(next)
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))

                        Toggle("跟随系统明暗", isOn: Binding(
                            get: { viewModel.draftVRMStudio.autoFollowSystemAppearance },
                            set: { val in
                                var next = viewModel.draftVRMStudio
                                next.autoFollowSystemAppearance = val
                                viewModel.draftVRMStudio = next
                                callbacks.onCommitVRMStudio(next)
                            }
                        ))
                        .toggleStyle(.checkbox)
                        .font(.system(size: 11))
                    }
                }
            }

            NekoFormDivider()

            // 3. 360° 自由镜头与桌面观察模式
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("360° 镜头视角")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("桌面按住 ⌃ 拖拽旋转 · ⌃ 滚轮推拉")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("观察模式", isOn: Binding(
                        get: { viewModel.studioObserveMode },
                        set: { callbacks.onToggleStudioObserveMode($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .font(.system(size: 11))
                    .help("开启后可在桌面直接左键拖拽旋转镜头、滚轮推拉焦距（免按 ⌃ 键）")

                    NekoSubtleButton(
                        title: "复位正面",
                        isDisabled: !studio.hasCustomCamera
                    ) {
                        let next = viewModel.draftVRMStudio.resettingCamera()
                        viewModel.draftVRMStudio = next
                        callbacks.onCommitVRMStudio(next)
                    }
                }

                studioSliderRow(
                    label: "水平旋转",
                    valueText: "\(Int(studio.cameraYawDeg.rounded()))°",
                    value: Binding(
                        get: { viewModel.draftVRMStudio.cameraYawDeg },
                        set: { val in
                            var next = viewModel.draftVRMStudio
                            next.cameraYawDeg = val
                            viewModel.draftVRMStudio = next
                            callbacks.onPreviewVRMStudio(next)
                        }
                    ),
                    range: VRMStudioConfig.minCameraYawDeg...VRMStudioConfig.maxCameraYawDeg
                )

                studioSliderRow(
                    label: "俯仰角度",
                    valueText: "\(Int(studio.cameraPitchDeg.rounded()))°",
                    value: Binding(
                        get: { viewModel.draftVRMStudio.cameraPitchDeg },
                        set: { val in
                            var next = viewModel.draftVRMStudio
                            next.cameraPitchDeg = val
                            viewModel.draftVRMStudio = next
                            callbacks.onPreviewVRMStudio(next)
                        }
                    ),
                    range: VRMStudioConfig.minCameraPitchDeg...VRMStudioConfig.maxCameraPitchDeg
                )

                studioSliderRow(
                    label: "镜头焦距",
                    valueText: String(format: "%.2fx", studio.cameraZoom),
                    value: Binding(
                        get: { viewModel.draftVRMStudio.cameraZoom },
                        set: { val in
                            var next = viewModel.draftVRMStudio
                            next.cameraZoom = val
                            viewModel.draftVRMStudio = next
                            callbacks.onPreviewVRMStudio(next)
                        }
                    ),
                    range: VRMStudioConfig.minCameraZoom...VRMStudioConfig.maxCameraZoom
                )
            }
        }
    }

    private func studioSliderRow(
        label: String,
        valueText: String,
        value: Binding<Double>,
        range: ClosedRange<Double>
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 54, alignment: .leading)
            Slider(
                value: value,
                in: range,
                onEditingChanged: { editing in
                    if !editing {
                        callbacks.onCommitVRMStudio(viewModel.draftVRMStudio)
                    }
                }
            )
            .controlSize(.small)
            Text(valueText)
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
    }

    fileprivate static func color(fromHex hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard cleaned.count == 6, let rgb = UInt64(cleaned, radix: 16) else {
            return Color(red: 1.0, green: 0.96, blue: 0.85)
        }
        let r = Double((rgb >> 16) & 0xFF) / 255.0
        let g = Double((rgb >> 8) & 0xFF) / 255.0
        let b = Double(rgb & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

/// 2D 球面触控打光盘（Light Orbit Pad）：顶视极坐标映射 360° 方位角与 -15°~75° 仰角
private struct LightOrbitPadView: View {
    let azimuthDeg: Double
    let elevationDeg: Double
    let lightHex: String
    let onDragChanged: (Double, Double) -> Void
    let onDragEnded: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    private let padSize: CGFloat = 124
    private let handleInset: CGFloat = 14

    var body: some View {
        let lightColor = VRMStudioSettingsCard.color(fromHex: lightHex)
        let maxR = (padSize * 0.5) - handleInset
        let center = CGPoint(x: padSize * 0.5, y: padSize * 0.5)
        let handle = handlePosition(center: center, maxR: maxR)

        VStack(spacing: 4) {
            ZStack {
                Canvas { ctx, size in
                    let c = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
                    let outerR = min(size.width, size.height) * 0.5 - 2
                    let innerOrbitR = outerR - handleInset + 2

                    // 深空影棚底盘渐变
                    let bgRect = CGRect(x: c.x - outerR, y: c.y - outerR, width: outerR * 2, height: outerR * 2)
                    let bgColors: [Color] = colorScheme == .dark
                        ? [Color(red: 0.16, green: 0.18, blue: 0.28), Color(red: 0.08, green: 0.09, blue: 0.16)]
                        : [Color(red: 0.22, green: 0.25, blue: 0.38), Color(red: 0.13, green: 0.15, blue: 0.25)]
                    ctx.fill(
                        Path(ellipseIn: bgRect),
                        with: .radialGradient(
                            Gradient(colors: bgColors),
                            center: c,
                            startRadius: 2,
                            endRadius: outerR
                        )
                    )

                    // 光束投影晕染（从光球照向中心猫娘）
                    ctx.fill(
                        Path(ellipseIn: bgRect),
                        with: .radialGradient(
                            Gradient(colors: [lightColor.opacity(0.32), .clear]),
                            center: handle,
                            startRadius: 2,
                            endRadius: outerR * 1.15
                        )
                    )

                    // 经纬环与十字准星
                    let gridColor = Color.white.opacity(0.16)
                    for scale in [0.35, 0.68, 1.0] as [CGFloat] {
                        let r = innerOrbitR * scale
                        let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                        ctx.stroke(ring, with: .color(gridColor), lineWidth: 0.8)
                    }
                    var cross = Path()
                    cross.move(to: CGPoint(x: c.x - innerOrbitR, y: c.y))
                    cross.addLine(to: CGPoint(x: c.x + innerOrbitR, y: c.y))
                    cross.move(to: CGPoint(x: c.x, y: c.y - innerOrbitR))
                    cross.addLine(to: CGPoint(x: c.x, y: c.y + innerOrbitR))
                    ctx.stroke(cross, with: .color(Color.white.opacity(0.12)), lineWidth: 0.7)

                    // 光线连线
                    var ray = Path()
                    ray.move(to: c)
                    ray.addLine(to: handle)
                    ctx.stroke(ray, with: .color(lightColor.opacity(0.55)), style: StrokeStyle(lineWidth: 1.4, dash: [3, 2]))

                    // 中心角色锚点
                    let centerDot = Path(ellipseIn: CGRect(x: c.x - 4.5, y: c.y - 4.5, width: 9, height: 9))
                    ctx.fill(centerDot, with: .color(Color.white.opacity(0.85)))

                    // 外框描边
                    ctx.stroke(Path(ellipseIn: bgRect), with: .color(Color.white.opacity(0.20)), lineWidth: 1.0)
                }

                // 方位角文字标示（上背光、下正面）
                VStack {
                    Text("背")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.45))
                        .padding(.top, 4)
                    Spacer()
                    Text("正")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .padding(.bottom, 4)
                }

                // 可拖动发光小太阳句柄
                Circle()
                    .fill(lightColor)
                    .frame(width: 15, height: 15)
                    .overlay(Circle().stroke(Color.white, lineWidth: 1.8))
                    .shadow(color: lightColor.opacity(0.85), radius: 5)
                    .position(handle)
            }
            .frame(width: padSize, height: padSize)
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let dx = Double(value.location.x - center.x)
                        let dy = Double(value.location.y - center.y)
                        let dist = min(Double(maxR), hypot(dx, dy))
                        // 顶视映射：正下 (+Y) = 0° 正前方，正右 (+X) = 90° 右侧光，正上 (-Y) = 180° 背光
                        let rawAz = atan2(dx, dy) * 180.0 / .pi
                        let az = VRMStudioConfig.normalizeAzimuth(rawAz)
                        let rNorm = max(0.0, min(1.0, dist / max(1.0, Double(maxR))))
                        let el = VRMStudioConfig.maxLightElevationDeg
                            - rNorm * (VRMStudioConfig.maxLightElevationDeg - VRMStudioConfig.minLightElevationDeg)
                        onDragChanged(az, el)
                    }
                    .onEnded { _ in
                        onDragEnded()
                    }
            )
            .accessibilityLabel("3D 自由旋转灯触控打光盘")

            Text("拖光球 360° 打光")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
    }

    private func handlePosition(center: CGPoint, maxR: CGFloat) -> CGPoint {
        let elSpan = VRMStudioConfig.maxLightElevationDeg - VRMStudioConfig.minLightElevationDeg
        let rNorm = max(0.0, min(1.0, (VRMStudioConfig.maxLightElevationDeg - elevationDeg) / max(1.0, elSpan)))
        let r = CGFloat(rNorm) * maxR
        let azRad = azimuthDeg * .pi / 180.0
        return CGPoint(
            x: center.x + r * CGFloat(sin(azRad)),
            y: center.y + r * CGFloat(cos(azRad))
        )
    }
}

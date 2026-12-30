import AppKit
import CoreGraphics
import Foundation

/// 64×64 降采样 Alpha 掩码（用于透明悬浮窗的像素级精准鼠标穿透，消除椭圆热区死角）
public struct AlphaHitMask: Sendable {
    public let size: Int
    private let bits: [UInt8]

    public init(size: Int, bitsetBase64: String) {
        self.size = size
        if let decoded = Data(base64Encoded: bitsetBase64), decoded.count >= (size * size) / 8 {
            self.bits = Array(decoded)
        } else {
            self.bits = [UInt8](repeating: 0xFF, count: max(1, (size * size + 7) / 8))
        }
    }

    /// 从原生透明 NSImage 离线降采样构建 64×64 Alpha 掩码（供原生立绘回退模式使用）
    public init(from image: NSImage, size: Int = 64, spriteInsetRatio: CGFloat = 0.14) {
        self.size = size
        var bitBytes = [UInt8](repeating: 0, count: (size * size + 7) / 8)

        var proposed = NSRect(origin: .zero, size: image.size)
        if let cgImage = image.cgImage(forProposedRect: &proposed, context: nil, hints: nil) {
            var rgba = [UInt8](repeating: 0, count: size * size * 4)
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            if let ctx = CGContext(
                data: &rgba,
                width: size,
                height: size,
                bitsPerComponent: 8,
                bytesPerRow: size * 4,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ) {
                let inset = CGFloat(size) * spriteInsetRatio
                let drawRect = CGRect(
                    x: inset,
                    y: inset,
                    width: CGFloat(size) - inset * 2,
                    height: CGFloat(size) - inset * 2
                )
                ctx.interpolationQuality = .medium
                ctx.draw(cgImage, in: drawRect)

                // CoreGraphics 原点在左下，转换为与 Web canvas 统一的顶部向下行序
                for row in 0..<size {
                    let cgRow = size - 1 - row
                    for col in 0..<size {
                        let alpha = rgba[(cgRow * size + col) * 4 + 3]
                        if alpha > 18 {
                            let idx = row * size + col
                            bitBytes[idx >> 3] |= (1 << (idx & 7))
                        }
                    }
                }
            }
        }
        self.bits = bitBytes
    }

    /// 掩码中是否存在任何不透明命中点
    public var hasOpaquePixels: Bool {
        bits.contains { $0 != 0 }
    }

    /// 查询归一化坐标 (nx: 0...1 左到右, nyTopDown: 0...1 上到下) 是否落在不透明像素或外扩缓冲带内
    public func isHit(nx: Double, nyTopDown: Double, expandCells: Int = 1) -> Bool {
        guard nx >= 0.0, nx <= 1.0, nyTopDown >= 0.0, nyTopDown <= 1.0, size > 0 else {
            return false
        }
        let cx = min(size - 1, max(0, Int(nx * Double(size))))
        let cy = min(size - 1, max(0, Int(nyTopDown * Double(size))))

        let r = max(0, expandCells)
        for dy in -r...r {
            let y = cy + dy
            if y < 0 || y >= size { continue }
            for dx in -r...r {
                let x = cx + dx
                if x < 0 || x >= size { continue }
                let idx = y * size + x
                let byteIdx = idx >> 3
                if byteIdx < bits.count && (bits[byteIdx] & (1 << (idx & 7))) != 0 {
                    return true
                }
            }
        }
        return false
    }
}

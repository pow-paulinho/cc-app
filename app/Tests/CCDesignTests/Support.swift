import AppKit
import CCTokens
import SwiftUI

/// The repository's root: this file is app/Tests/CCDesignTests/Support.swift.
let repository = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()

/// The TTFs make-app.sh copies into the app, where they are vendored.
let vendoredFonts = repository.appendingPathComponent("vendor/design-system/fonts", isDirectory: true)

/// A view drawn into sRGB pixels, row 0 at the top, to look at what it draws.
struct Pixels {
    let width: Int
    let height: Int
    private let bytes: [UInt8]

    @MainActor
    init?<Content: View>(_ content: Content, width: Int, height: Int) {
        let renderer = ImageRenderer(content: content.frame(width: CGFloat(width), height: CGFloat(height)))
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        self.width = width
        self.height = height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.bytes = bytes
    }

    /// The pixel at a point, x from the left and y from the top, unpremultiplied.
    func color(x: Int, y: Int) -> CCRGBA {
        let offset = (y * width + x) * 4
        let alpha = bytes[offset + 3]
        func channel(_ value: UInt8) -> UInt8 {
            alpha == 0 ? 0 : UInt8(min(255, (Double(value) * 255 / Double(alpha)).rounded()))
        }
        return CCRGBA(
            red: channel(bytes[offset]), green: channel(bytes[offset + 1]), blue: channel(bytes[offset + 2]),
            alpha: Double(alpha) / 255)
    }
}

/// Whether two colours are within a step or two of each other, channel by channel.
func similar(_ a: CCRGBA, _ b: CCRGBA, within steps: Int = 3) -> Bool {
    abs(Int(a.red) - Int(b.red)) <= steps && abs(Int(a.green) - Int(b.green)) <= steps
        && abs(Int(a.blue) - Int(b.blue)) <= steps && abs(a.alpha - b.alpha) <= Double(steps) / 255
}

import CCTokens
import CoreGraphics
import Foundation
import ImageIO

/// A screen drawn into pixels, in sRGB, at ``scale`` pixels a point: what RenderScreens
/// writes as a PNG.
public struct CCPicture {
    /// Two pixels a point, as a Retina display draws. A window draws at the scale of the
    /// display it is on, so a picture is 2x only when its window was: RenderScreens opens
    /// its windows on a display of its own at 2x, and the renderer refuses any other.
    public static let scale = 2

    public let image: CGImage
    /// The size drawn, in points.
    public let points: CGSize

    public init(image: CGImage, points: CGSize) {
        self.image = image
        self.points = points
    }

    public var pixelWidth: Int { image.width }
    public var pixelHeight: Int { image.height }

    /// The picture as a PNG, its colour profile sRGB and its resolution 144 dpi, which
    /// marks it 2x.
    public func png() throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.png" as CFString, 1, nil)
        else { throw CCPictureError("ImageIO cannot write a PNG") }
        let dpi = 72 * Self.scale
        let properties = [kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi] as CFDictionary
        CGImageDestinationAddImage(destination, image, properties)
        guard CGImageDestinationFinalize(destination) else { throw CCPictureError("ImageIO could not finish the PNG") }
        return data as Data
    }

    public func write(to url: URL) throws {
        try png().write(to: url, options: .atomic)
    }
}

/// Why a picture could not be drawn, written or read.
public struct CCPictureError: Error, CustomStringConvertible, Equatable {
    public let description: String

    public init(_ description: String) {
        self.description = description
    }
}

/// Where a picture belongs in the catalog: what RenderScreens names its file after, and what
/// index.json says of it.
public struct CCPictureSpec: Sendable, Equatable {
    /// The size name of a screen's minimum size.
    public static let minimum = "minimum"

    public let screen: String
    public let state: String
    public let theme: CCTheme
    /// "minimum", or the size in points, as "1440x960".
    public let size: String
    /// The screen's size, in points: below its window's band, which a picture of the whole
    /// window adds to it.
    public let points: CGSize

    public init(screen: String, state: String, theme: CCTheme, size: String, points: CGSize) {
        self.screen = screen
        self.state = state
        self.theme = theme
        self.size = size
        self.points = points
    }

    /// The picture's file name: screen, state, theme and size.
    public var file: String { "\(screen)-\(state)-\(theme.rawValue)-\(size).png" }

    /// The screen's size in pixels, without its window's band.
    public var pixelWidth: Int { Int(points.width) * CCPicture.scale }
    public var pixelHeight: Int { Int(points.height) * CCPicture.scale }
}

extension CCCatalog {
    /// The sizes every state of a screen is drawn at: its minimum size, then ``wideSize``. A
    /// window a person cannot resize has one size, its minimum, and is drawn at that only.
    public static func sizes(of screen: CCScreen) -> [(name: String, points: CGSize)] {
        let wide = "\(Int(wideSize.width))x\(Int(wideSize.height))"
        guard screen.isResizable else { return [(CCPictureSpec.minimum, screen.minimumSize)] }
        return [(CCPictureSpec.minimum, screen.minimumSize), (wide, wideSize)]
    }

    /// Every picture RenderScreens draws: each state of each entry, in each theme, at each
    /// size.
    public static var pictures: [CCPictureSpec] {
        entries.flatMap { entry in
            entry.states.flatMap { state in
                CCTheme.allCases.flatMap { theme in
                    sizes(of: entry.screen).map { size in
                        CCPictureSpec(
                            screen: entry.screen.id, state: state.name, theme: theme, size: size.name, points: size.points)
                    }
                }
            }
        }
    }
}

/// An image's pixels as 8-bit sRGB, row 0 at the top, to look at what it holds.
public struct CCPixels: Sendable, Equatable {
    public let width: Int
    public let height: Int
    /// Red, green, blue and alpha for each pixel, the colour premultiplied by the alpha.
    public let bytes: [UInt8]

    public init?(_ image: CGImage) {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    /// How far a pixel can be from the first, in levels of any channel, while the picture still
    /// counts as one flat colour. A live capture's rounded window corners leave a few pixels a
    /// level or two off the canvas: a picture with nothing else in it shows nothing.
    public static let flatTolerance = 3

    /// Every pixel is within ``flatTolerance`` of the first, in each channel: the picture shows
    /// nothing.
    public var isFlat: Bool {
        bytes.withUnsafeBufferPointer { channels in
            guard channels.count >= 4 else { return true }
            let first = (Int(channels[0]), Int(channels[1]), Int(channels[2]), Int(channels[3]))
            var offset = 0
            while offset + 3 < channels.count {
                if abs(Int(channels[offset]) - first.0) > Self.flatTolerance
                    || abs(Int(channels[offset + 1]) - first.1) > Self.flatTolerance
                    || abs(Int(channels[offset + 2]) - first.2) > Self.flatTolerance
                    || abs(Int(channels[offset + 3]) - first.3) > Self.flatTolerance
                {
                    return false
                }
                offset += 4
            }
            return true
        }
    }

    /// The pixel at a point, x from the left and y from the top, its alpha taken out.
    public func color(x: Int, y: Int) -> CCRGBA {
        let offset = (y * width + x) * 4
        let full = Double(UInt8.max)
        let alpha = Double(bytes[offset + 3])
        func channel(_ index: Int) -> UInt8 {
            alpha == 0 ? 0 : UInt8(min(full, (Double(bytes[offset + index]) * full / alpha).rounded()))
        }
        let (red, green, blue) = (channel(0), channel(1), channel(2))
        return CCRGBA(red: red, green: green, blue: blue, alpha: alpha / full)
    }
}

/// What RenderScreens checks of every file it should have written.
public enum CCPictureCheck {
    /// What is wrong with the file a picture should be in: nil when it is there, a PNG of the
    /// picture's size in pixels, and of the band `band` points tall over it where the picture
    /// is of its whole window, sRGB, marked 2x, and not one flat colour.
    public static func problem(with spec: CCPictureSpec, band: CGFloat = 0, in folder: URL) -> String? {
        let bandPixels = Int((band * CGFloat(CCPicture.scale)).rounded())
        return problem(at: folder.appendingPathComponent(spec.file), width: spec.pixelWidth, height: spec.pixelHeight + bandPixels)
    }

    /// What is wrong with the PNG at `url`, which should be `width` by `height` pixels: nil
    /// when nothing is.
    public static func problem(at url: URL, width: Int, height: Int) -> String? {
        let name = url.lastPathComponent
        guard FileManager.default.fileExists(atPath: url.path) else { return "\(name): no file" }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source),
            (type as String) == "public.png", CGImageSourceGetCount(source) == 1,
            let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return "\(name): not a PNG ImageIO can read" }
        guard image.width == width, image.height == height else {
            return "\(name): \(image.width)x\(image.height) pixels, not \(width)x\(height)"
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        guard isSRGB(image, properties: properties) else { return "\(name): not sRGB" }
        // A PNG keeps its resolution in whole pixels a metre, so 144 dpi reads back a hair under.
        let dpi = (properties[kCGImagePropertyDPIWidth] as? NSNumber).map { Int($0.doubleValue.rounded()) }
        guard dpi == 72 * CCPicture.scale else { return "\(name): \(dpi.map { String($0) } ?? "no") dpi, not 2x" }
        guard let pixels = CCPixels(image) else { return "\(name): its pixels cannot be read" }
        if pixels.isFlat {
            return "\(name): one flat colour, \(pixels.color(x: 0, y: 0))"
        }
        return nil
    }

    /// The image's colours are sRGB: by its colour space's name, or by its ICC profile.
    static func isSRGB(_ image: CGImage, properties: [CFString: Any]) -> Bool {
        guard let space = image.colorSpace, let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
        if let name = space.name, name == CGColorSpace.sRGB { return true }
        if let profile = space.copyICCData(), let expected = sRGB.copyICCData(), (profile as Data) == (expected as Data) {
            return true
        }
        return (properties[kCGImagePropertyProfileName] as? String) == "sRGB IEC61966-2.1"
    }
}

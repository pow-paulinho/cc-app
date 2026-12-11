import AppKit
import CCDesign
import CCTokens
import SwiftUI
import Testing

/// The colour tokens as AppKit and SwiftUI colours: each the light value in a light
/// appearance and the dark value in a dark one. On the main actor, where AppKit and
/// SwiftUI draw.
@MainActor @Suite struct ColorTests {
    func resolved(_ color: NSColor, in name: NSAppearance.Name) throws -> CCRGBA {
        let appearance = try #require(NSAppearance(named: name))
        var converted: NSColor?
        appearance.performAsCurrentDrawingAppearance {
            converted = color.usingColorSpace(.sRGB)
        }
        let srgb = try #require(converted)
        func byte(_ component: CGFloat) -> UInt8 { UInt8((component * 255).rounded()) }
        return CCRGBA(
            red: byte(srgb.redComponent), green: byte(srgb.greenComponent), blue: byte(srgb.blueComponent),
            alpha: Double(srgb.alphaComponent))
    }

    @Test func appearancesMapToThemes() throws {
        #expect(CCTheme(try #require(NSAppearance(named: .aqua))) == .light)
        #expect(CCTheme(try #require(NSAppearance(named: .darkAqua))) == .dark)
        #expect(CCTheme(try #require(NSAppearance(named: .vibrantDark))) == .dark)
        #expect(CCTheme(try #require(NSAppearance(named: .accessibilityHighContrastDarkAqua))) == .dark)
        #expect(CCTheme(try #require(NSAppearance(named: .accessibilityHighContrastAqua))) == .light)
        #expect(CCTheme(ColorScheme.dark) == .dark)
        #expect(CCTheme(ColorScheme.light) == .light)
    }

    @Test func everyColourTokenResolvesToItsValueInEachAppearance() throws {
        for token in CCColorToken.allCases {
            let color = NSColor.cc(token)
            let light = try resolved(color, in: .aqua)
            let dark = try resolved(color, in: .darkAqua)
            #expect(similar(light, token.value.light, within: 0), "\(token.rawValue) in light: \(light)")
            #expect(similar(dark, token.value.dark, within: 0), "\(token.rawValue) in dark: \(dark)")
        }
        // The generated namespace is the same colours.
        #expect(try resolved(CCNSColor.bg, in: .darkAqua) == CCColorToken.bg.value.dark)
    }

    @Test func swiftUIColoursFollowTheColourScheme() throws {
        guard #available(macOS 14, *) else { return }
        for token in CCColorToken.allCases {
            for (scheme, value) in [(ColorScheme.light, token.value.light), (.dark, token.value.dark)] {
                var environment = EnvironmentValues()
                environment.colorScheme = scheme
                let color = Color.cc(token).resolve(in: environment)
                let channels = [color.red, color.green, color.blue].map { UInt8((Double($0) * 255).rounded()) }
                let rgba = CCRGBA(red: channels[0], green: channels[1], blue: channels[2], alpha: Double(color.opacity))
                #expect(similar(rgba, value, within: 1), "\(token.rawValue) in \(scheme): \(rgba), not \(value)")
            }
        }
    }

    @Test func aViewDrawsATokenInTheThemeOfItsColourScheme() throws {
        for scheme in [ColorScheme.light, .dark] {
            let pixels = try #require(Pixels(Rectangle().fill(CCColor.textPrimary).environment(\.colorScheme, scheme), width: 4, height: 4))
            let expected = CCColorToken.textPrimary.value[CCTheme(scheme)]
            #expect(similar(pixels.color(x: 2, y: 2), expected), "\(scheme): \(pixels.color(x: 2, y: 2)), not \(expected)")
        }
    }
}

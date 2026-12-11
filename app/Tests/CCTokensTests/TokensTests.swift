import CCTokens
import Foundation
import Testing

/// CCTokens against vendor/design-system/tokens.json, token by token: what the generator
/// wrote is what the file says, in both themes.
@Suite struct TokensTests {
    let file: TokensFile
    let skips: SkipFile

    init() throws {
        file = try TokensFile.read()
        skips = try SkipFile.read()
    }

    /// The value of a token in a theme as CSS has it: the dark value where there is one,
    /// and a var() resolved in the same theme.
    func expected(_ name: String, _ theme: CCTheme, seen: Set<String> = []) throws -> TokenValue {
        let entry = try #require(file.entry(name), "tokens.json has no \(name)")
        let text = theme == .dark ? entry.dark ?? entry.value : entry.value
        if let target = CSSReader.alias(text) {
            #expect(!seen.contains(target), "\(name) is part of a var() cycle")
            return try expected(target, theme, seen: seen.union([name]))
        }
        return try CSSReader.value(text)
    }

    @Test func everyGroupIsGeneratedOrSkipped() {
        let groups = file.groups.map(\.name).filter { !skips.groups.contains($0) }
        #expect(Set(groups) == Set(CCTokenGroup.allCases.map(\.rawValue)))
        let known = TokensFile.metadata.union(TokensFile.collections).union(groups).union(skips.groups)
        #expect(Set(file.keys).subtracting(known).isEmpty)
    }

    @Test func everyTokenMatchesInBothThemes() throws {
        var checked = 0
        for (group, entry) in file.entries where !skips.groups.contains(group) {
            if skips.tokens.contains(entry.name) {
                #expect(GeneratedToken.all[entry.name] == nil, "\(entry.name) is skipped but generated")
                continue
            }
            let token = try #require(GeneratedToken.all[entry.name], "\(entry.name) is not generated")
            #expect(token.group.rawValue == group, "\(entry.name) is in \(group), generated in \(token.group)")
            for theme in CCTheme.allCases {
                let value = try expected(entry.name, theme)
                #expect(token.value(theme) == value, "\(entry.name) in \(theme): \(token.value(theme)), not \(value)")
            }
            checked += 1
        }
        // Nothing is generated that tokens.json does not have.
        #expect(checked == GeneratedToken.all.count)
    }

    @Test func everyDarkValueIsGenerated() throws {
        var counts: [String: Int] = [:]
        for (group, entry) in file.entries where !skips.tokens.contains(entry.name) {
            guard let dark = entry.dark else { continue }
            counts[group, default: 0] += 1
            let token = try #require(GeneratedToken.all[entry.name])
            let value = try CSSReader.alias(dark).map { try expected($0, .dark) } ?? CSSReader.value(dark)
            #expect(token.dark == value, "\(entry.name) in dark: \(token.dark), not \(value)")
        }
        // The dark values tokens.json had when CC-11 vendored it. Re-vendoring a file with
        // more or fewer moves these numbers, and this test with them.
        #expect(counts == ["color": 30, "shadow": 3, "layer": 1])
    }

    @Test func everyAliasResolvesToItsTarget() throws {
        var aliases = 0
        for (_, entry) in file.entries where !skips.tokens.contains(entry.name) {
            for theme in CCTheme.allCases {
                let text = theme == .dark ? entry.dark ?? entry.value : entry.value
                guard let target = CSSReader.alias(text) else { continue }
                aliases += 1
                let token = try #require(GeneratedToken.all[entry.name])
                let resolved = try #require(GeneratedToken.all[target], "\(entry.name) names \(target), which is not generated")
                #expect(token.value(theme) == resolved.value(theme), "\(entry.name) in \(theme) is not \(target)")
            }
        }
        // radius-card, radius-button and radius-input, in both themes.
        #expect(aliases >= 6)
    }

    @Test func themesAreTheFilesThemes() {
        let themes = file.themes.map(\.id).filter { !skips.themes.contains($0) }
        #expect(themes == CCTheme.allCases.map(\.rawValue))
    }

    @Test func fontsAreTheFilesFonts() throws {
        let fonts = file.fonts.filter { !skips.fonts.contains($0.file) }
        #expect(fonts.count == CCFontFace.allCases.count)
        for font in fonts {
            let face = try #require(CCFontFace.allCases.first { $0.webFile == font.file }, "no face for \(font.file)")
            #expect(face.family == font.family)
            #expect(face.weight == font.weight)
            let ttf = repository.appendingPathComponent("vendor/design-system/fonts/\(face.fileName)")
            #expect(FileManager.default.fileExists(atPath: ttf.path), "\(face.fileName) is not vendored")
        }
        // Light to SemiBold: never Bold or ExtraBold.
        #expect(CCFontFace.allCases.allSatisfy { $0.weight <= 600 })
    }

    @Test func typeStylesAreTheFilesStyles() throws {
        let styles = file.typeStyles.filter { !skips.typeStyles.contains($0.class) }
        #expect(styles.map(\.class) == CCTypeStyleToken.allCases.map(\.rawValue))
        for entry in styles {
            let style = try #require(CCTypeStyleToken(rawValue: entry.class)).style
            #expect(style.size.rawValue == entry.size)
            #expect(style.weight.rawValue == entry.weight)
            #expect(style.family.rawValue == entry.family ?? "font-sans")
            #expect(style.color?.rawValue == entry.color)
            #expect(style.uppercase == (entry.transform == "uppercase"))
            let tracking = try entry.tracking.map(CSSReader.em) ?? 0
            #expect(style.tracking == tracking)
            if let token = CCNumberToken(rawValue: entry.lineHeight) {
                #expect(style.lineHeight == .token(token))
            } else {
                let multiple = try #require(Double(entry.lineHeight))
                #expect(style.lineHeight == .multiple(multiple))
            }
            // A style in a bundled family resolves to a bundled face; font-mono has none.
            if style.family == .fontSans {
                let weight = try #require(file.entry(entry.weight).flatMap { Int($0.value) })
                #expect(style.face?.weight == weight)
            } else {
                #expect(style.face == nil)
            }
        }
    }

    @Test func everySkipNamesSomethingAndSaysWhy() {
        let names = Set(file.entries.map(\.entry.name))
        for skip in skips.skip {
            #expect(skip.reason.split(separator: " ").count >= 3, "a skip needs a reason")
            if let token = skip.token { #expect(names.contains(token), "skip.json names \(token)") }
            if let style = skip.typeStyle {
                #expect(file.typeStyles.contains { $0.class == style }, "skip.json names \(style)")
            }
        }
    }

    @Test func sourceIsTheVendoredCommit() throws {
        struct Provenance: Decodable {
            let repository: String
            let commit: String
        }
        let provenance = try decode(Provenance.self, from: "vendor/design-system/PROVENANCE.json")
        #expect(CCTokenSource.repository == provenance.repository)
        #expect(CCTokenSource.commit == provenance.commit)
    }
}

import CCTokens
import Foundation

/// Reads the CSS values of tokens.json on its own, so the tests check the generator's
/// reading of them rather than repeat it. It knows the forms tokens.json uses and fails on
/// any other.
enum CSSReader {
    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// The token a var() names, or nil when the value is not an alias.
    static func alias(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.hasPrefix("var(--"), text.hasSuffix(")") else { return nil }
        return String(text.dropFirst("var(--".count).dropLast())
    }

    /// A value, of the kind its syntax says it is.
    static func value(_ text: String) throws -> TokenValue {
        let text = text.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("linear-gradient(") { return .gradient(try gradient(text)) }
        if text.hasPrefix("cubic-bezier(") { return .easing(try easing(text)) }
        if let seconds = duration(text) { return .duration(seconds) }
        // As generate.ts reads it: alone, 0 could be a length or a number.
        if text == "0" { throw Failure(description: "0 alone could be a length or a number") }
        if let length = length(text) { return .length(length) }
        if let number = Double(text) { return .number(number) }
        if let color = try? color(text) { return .color(color) }
        if let layers = try? shadow(text) { return .shadow(layers) }
        // One bare word is a keyword, not a font stack: a stack of one font quotes its name.
        if let names = try? family(text), names.count > 1 || text.hasPrefix("'") || text.hasPrefix("\"") {
            return .family(names)
        }
        throw Failure(description: "\(text) is no value the tests can read")
    }

    /// Splits at the commas that are not inside parentheses.
    static func split(_ text: String, by separator: Character) -> [String] {
        var parts: [String] = []
        var current = ""
        var depth = 0
        for character in text {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            if character == separator && depth == 0 {
                parts.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(character)
            }
        }
        parts.append(current.trimmingCharacters(in: .whitespaces))
        return parts
    }

    static func arguments(_ text: String, of function: String) throws -> String {
        guard text.hasPrefix(function + "("), text.hasSuffix(")") else {
            throw Failure(description: "\(text) is not \(function)()")
        }
        return String(text.dropFirst(function.count + 1).dropLast())
    }

    static func color(_ text: String) throws -> CCRGBA {
        if text.hasPrefix("#") {
            let digits = Array(text.dropFirst())
            guard digits.count == 6, let value = UInt32(String(digits), radix: 16) else {
                throw Failure(description: "\(text) is not #RRGGBB")
            }
            return CCRGBA(
                red: UInt8(value >> 16), green: UInt8((value >> 8) & 0xFF), blue: UInt8(value & 0xFF), alpha: 1)
        }
        let function = text.hasPrefix("rgba(") ? "rgba" : "rgb"
        let inside = try arguments(text, of: function)
        // rgba(1, 2, 3, 0.5) or rgb(1 2 3 / 50%).
        let parts = inside.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map(String.init)
        guard parts.count == 3 || parts.count == 4 else { throw Failure(description: "\(text) has no 3 or 4 parts") }
        let channels = try parts.prefix(3).map { part -> UInt8 in
            guard let channel = UInt8(part) else { throw Failure(description: "\(part) is no channel") }
            return channel
        }
        var alpha = 1.0
        if parts.count == 4 {
            let part = parts[3]
            if part.hasSuffix("%"), let percent = Double(part.dropLast()) {
                alpha = percent / 100
            } else if let value = Double(part) {
                alpha = value
            } else {
                throw Failure(description: "\(part) is no alpha")
            }
        }
        return CCRGBA(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
    }

    static func length(_ text: String) -> Double? {
        if text == "0" { return 0 }
        guard text.hasSuffix("px") else { return nil }
        return Double(text.dropLast(2))
    }

    static func duration(_ text: String) -> Double? {
        if text.hasSuffix("ms"), let milliseconds = Double(text.dropLast(2)) { return milliseconds / 1000 }
        if text.hasSuffix("s"), let seconds = Double(text.dropLast()) { return seconds }
        return nil
    }

    static func easing(_ text: String) throws -> CCCubicBezier {
        let numbers = try split(arguments(text, of: "cubic-bezier"), by: ",").map { part -> Double in
            guard let number = Double(part) else { throw Failure(description: "\(part) is no number") }
            return number
        }
        guard numbers.count == 4 else { throw Failure(description: "\(text) has no 4 numbers") }
        return CCCubicBezier(x1: numbers[0], y1: numbers[1], x2: numbers[2], y2: numbers[3])
    }

    static func shadow(_ text: String) throws -> [CCShadowLayer] {
        try split(text, by: ",").map { layer in
            var words = split(layer, by: " ").filter { !$0.isEmpty }
            let inset = words.first == "inset"
            if inset { words.removeFirst() }
            guard let last = words.popLast() else { throw Failure(description: "\(layer) is empty") }
            let color = try color(last)
            let lengths = try words.map { word -> Double in
                guard let length = length(word) else { throw Failure(description: "\(word) is no length") }
                return length
            }
            guard (2...4).contains(lengths.count) else { throw Failure(description: "\(layer) has no 2 to 4 lengths") }
            let blur = lengths.count > 2 ? lengths[2] : 0
            let spread = lengths.count > 3 ? lengths[3] : 0
            return CCShadowLayer(x: lengths[0], y: lengths[1], blur: blur, spread: spread, color: color, inset: inset)
        }
    }

    static func gradient(_ text: String) throws -> CCLinearGradient {
        let parts = try split(arguments(text, of: "linear-gradient"), by: ",")
        guard let first = parts.first, first.hasSuffix("deg"), let angle = Double(first.dropLast(3)) else {
            throw Failure(description: "\(text) does not start with an angle in deg")
        }
        let stops = try parts.dropFirst().map { part -> CCGradientStop in
            let words = split(part, by: " ")
            guard words.count == 2, words[1].hasSuffix("%"), let percent = Double(words[1].dropLast()) else {
                throw Failure(description: "\(part) is no colour stop with a percentage")
            }
            return CCGradientStop(color: try color(words[0]), location: percent / 100)
        }
        return CCLinearGradient(angle: angle, stops: stops)
    }

    static func family(_ text: String) throws -> [String] {
        try split(text, by: ",").map { name in
            if name.hasPrefix("'") || name.hasPrefix("\"") {
                return String(name.dropFirst().dropLast())
            }
            guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" }) else {
                throw Failure(description: "\(name) is no font family")
            }
            return name
        }
    }

    /// A tracking in em, as a fraction of the size.
    static func em(_ text: String) throws -> Double {
        guard text.hasSuffix("em"), let value = Double(text.dropLast(2)) else {
            throw Failure(description: "\(text) is not in em")
        }
        return value
    }
}

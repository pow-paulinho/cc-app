import Foundation

/// What the console's Connect a machine table calls this Mac once it is paired:
/// `CC for Mac · <Mac model> · <date>`.
///
/// Never the computer's name, which often holds the person's, and never a user's: it is
/// made only of the model the app reads from the hardware (`hw.model`, such as Mac15,6)
/// and the day it paired, so nothing else can reach it.
public enum MachineLabel {
    /// The longest label the board keeps (apps/api/src/routes/identity.ts:207).
    public static let maximumLength = 80

    public static func make(model: String, date: Date, timeZone: TimeZone = .current) -> String {
        // Letters, digits and the model's punctuation only, as hw.model writes it.
        let kept = model.unicodeScalars.filter { scalar in
            scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || ",._ -".unicodeScalars.contains(scalar))
        }
        let trimmed = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespaces)
        let name = trimmed.isEmpty ? "Mac" : String(trimmed.prefix(40))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let day = calendar.dateComponents([.year, .month, .day], from: date)
        let text = String(
            format: "%04d-%02d-%02d", day.year ?? 1970, day.month ?? 1, day.day ?? 1)
        return String("CC for Mac · \(name) · \(text)".prefix(maximumLength))
    }
}

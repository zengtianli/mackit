import Foundation

/// Keep the engine/CLI contract intact: translate presentation strings at the GUI boundary.
/// The catalog is also shipped for dynamic engine labels and interpolated legacy messages.
enum L10n {
    private static let catalog: [String: [String: Any]] = {
        guard let url = Bundle.main.url(forResource: "Localizable", withExtension: "xcstrings"),
              let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let strings = object["strings"] as? [String: [String: Any]] else { return [:] }
        return strings
    }()
    static var language: String {
        Bundle.main.preferredLocalizations.first?.hasPrefix("zh") == true ? "zh-Hans" : "en"
    }
    private static let templates: [(String, NSRegularExpression)] = catalog.keys.sorted {
        let a = $0.replacingOccurrences(of: "%@", with: "").count
        let b = $1.replacingOccurrences(of: "%@", with: "").count
        return a == b ? $0 < $1 : a > b
    }.compactMap { key in
        guard key.contains("%@"), key != "%@" else { return nil }
        let pattern = "^" + key.components(separatedBy: "%@").map(NSRegularExpression.escapedPattern(for:)).joined(separator: "(.+?)") + "$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return nil }
        return (key, regex)
    }
    static func text(_ value: String) -> String {
        guard !value.isEmpty else { return value }
        let direct = String(localized: String.LocalizationValue(value), bundle: .main)
        if direct != value || language == "zh-Hans" { return direct }
        // Engine text and old interpolated strings arrive as complete values, not localized keys.
        for (key, regex) in templates {
            guard let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) else { continue }
            let arguments: [CVarArg] = (1..<match.numberOfRanges).map { index in
                Range(match.range(at: index), in: value).map { text(String(value[$0])) } ?? ""
            }
            let format = Bundle.main.localizedString(forKey: key, value: key, table: nil)
            return String(format: format, locale: Locale(identifier: language), arguments: arguments)
        }
        return value
    }
}

import Foundation

/// A presentation preference. Speech language belongs to the script and
/// never depends on this value, including in a headless MCP process.
package enum AppLanguage: String, CaseIterable, Sendable {
    case english = "en"
    case simplified = "zh-Hans"
    case traditional = "zh-Hant"
    case japanese = "ja"
    case russian = "ru"

    package static let system = "system"

    package var name: String {
        switch self {
        case .english: "English"
        case .simplified: "简体中文"
        case .traditional: "繁體中文"
        case .japanese: "日本語"
        case .russian: "Русский"
        }
    }

    package var locale: Locale { Locale(identifier: rawValue) }

    package static func resolve(_ preference: String, preferred: [String] = Locale.preferredLanguages) -> Self {
        if let explicit = Self(rawValue: preference) { return explicit }
        for tag in preferred {
            let language = Locale.Language(identifier: tag)
            switch language.languageCode?.identifier {
            case "zh": return language.script?.identifier == "Hant" ? .traditional : .simplified
            case "ja": return .japanese
            case "ru": return .russian
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    /// In a packaged app the GUI, MCP server and worker sit side by side.
    /// SwiftPM's generated Bundle.module otherwise points to the build tree.
    private static let resources: URL = {
        if let macOS = Bundle.main.executableURL?.resolvingSymlinksInPath().deletingLastPathComponent(),
           macOS.lastPathComponent == "MacOS", macOS.deletingLastPathComponent().lastPathComponent == "Contents" {
            return macOS.deletingLastPathComponent().appending(path: "Resources")
        }
        return Bundle.module.resourceURL ?? Bundle.module.bundleURL
    }()

    static let tables: [Self: [String: String]] = Dictionary(uniqueKeysWithValues: allCases.map { language in
        let name = language.rawValue
        // SwiftPM canonicalizes localization directory names to lowercase.
        for code in [name, name.lowercased()] {
            let file = resources.appending(path: "\(code).lproj/Localizable.strings")
            if let data = try? Data(contentsOf: file),
               let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String] {
                return (language, values)
            }
        }
        return (language, [:])
    })

    package func callAsFunction(_ key: TextKey, _ values: any CustomStringConvertible...) -> String {
        format(key, values.map(\.description))
    }

    func format(_ key: TextKey, _ parameters: [String]) -> String {
        let template = Self.tables[self]?[key.rawValue] ?? Self.tables[.english]?[key.rawValue] ?? key.rawValue
        guard !parameters.isEmpty else { return template }
        // Substitute in one pass. A voice name like "{1} 100%" is literal text.
        return template.replacing(/\{([0-9]+)\}/) { match in
            guard let index = Int(match.1), parameters.indices.contains(index) else { return String(match.0) }
            return parameters[index]
        }
    }

    package func seconds(_ milliseconds: Int, minimumFractionDigits: Int = 0) -> String {
        let seconds = Double(milliseconds) / 1000
        let number = seconds.formatted(.number.locale(locale).precision(.fractionLength(minimumFractionDigits...3)))
        return self(.seconds, number)
    }
}

/// Persist language-neutral arguments alongside a human-readable fallback.
/// Unknown keys from a newer runtime must not break decoding of older jobs.
package struct StudioMessage: Codable, Sendable {
    private let key: String
    private let arguments: [String]
    private let field: String?

    package init(_ key: TextKey, _ arguments: any CustomStringConvertible...) {
        self.key = key.rawValue
        self.arguments = arguments.map(\.description)
        self.field = nil
    }

    init(invalidField: TextKey, limit: Int) {
        self.key = TextKey.invalidInput.rawValue
        self.arguments = [String(limit)]
        self.field = invalidField.rawValue
    }

    func rendered(in language: AppLanguage, fallback: String) -> String {
        guard let key = TextKey(rawValue: key) else { return fallback }
        if let field {
            guard let label = TextKey(rawValue: field) else { return fallback }
            return language.format(key, [language(label)] + arguments)
        }
        return language.format(key, arguments)
    }

    var english: String { rendered(in: .english, fallback: key) }
}

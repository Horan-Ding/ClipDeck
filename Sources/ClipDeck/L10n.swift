import Foundation

enum L10n {
    nonisolated(unsafe) static var bundle: Bundle = .main

    static var isEnglish: Bool {
        if let preferred = bundle.preferredLocalizations.first {
            return preferred.lowercased().hasPrefix("en")
        }
        return Locale.preferredLanguages.first?.lowercased().hasPrefix("en") ?? false
    }

    static func tr(_ key: String) -> String {
        bundle.localizedString(forKey: key, value: key, table: nil)
    }

    static func fmt(_ key: String, _ args: CVarArg...) -> String {
        let format = tr(key)
        return String(format: format, locale: Locale.current, arguments: args)
    }
}

import Foundation

public enum L10n {
    #if SWIFT_PACKAGE
    static let bundle = Bundle.module
    #else
    static let bundle = Bundle.main
    #endif

    // Match the resolved app translation, including per-app overrides and fallback.
    static var language: String { bundle.preferredLocalizations.first ?? "en" }

    public static func text(_ key: String, _ arguments: any CustomStringConvertible...) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        guard !arguments.isEmpty else { return format }
        return String(format: format, locale: .current, arguments: arguments.map(\.description))
    }

    public static func count(_ key: String, _ value: Int) -> String {
        let format = bundle.localizedString(forKey: key, value: nil, table: nil)
        return String.localizedStringWithFormat(format, Int64(value))
    }
}

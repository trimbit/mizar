import Foundation

public enum MizarStrings {
    /// The app bundle follows the preferred macOS language. Bare SwiftPM builds use English.
    public static func text(_ key: String, _ arguments: String...) -> String {
        localized(key, arguments: arguments, in: .main)
    }

    static func localized(_ key: String, arguments: [String], in bundle: Bundle) -> String {
        let format = bundle.localizedString(forKey: key, value: key, table: nil)
        return arguments.isEmpty ? format : String(format: format, arguments: arguments)
    }
}

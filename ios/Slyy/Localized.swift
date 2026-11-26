import Foundation

/// Text from `Localizable.strings`. With arguments the value is a format
/// string (`%@`). SwiftUI views use `LocalizedStringKey` literals instead.
func localized(_ key: String, _ arguments: CVarArg...) -> String {
    let format = NSLocalizedString(key, comment: "")
    return arguments.isEmpty ? format : String(format: format, arguments: arguments)
}

import Foundation
import PickerCore

/// The one lookup for user-facing text (C-13, D-11). Empty string when the key is missing.
enum L10n {
    nonisolated(unsafe) static var bundle: Bundle = .main

    static func string(_ key: L10nKey, _ args: CVarArg...) -> String {
        string(key, arguments: args)
    }

    static func string(_ key: L10nKey, arguments args: [CVarArg]) -> String {
        let raw = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
        if raw == key.rawValue { return "" }
        if args.isEmpty { return raw }
        return String(format: raw, arguments: args)
    }

    /// A key with the arguments a model view carries.
    static func string(_ key: L10nKey, model args: [L10nArgument]) -> String {
        string(
            key,
            arguments: args.map { arg -> CVarArg in
                switch arg {
                case .string(let s): return s
                case .int(let i): return i
                }
            })
    }
}

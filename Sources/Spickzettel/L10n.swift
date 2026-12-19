import Foundation

/// Localized text. The English text is the key; translations live in
/// `Resources/<language>.lproj/Localizable.strings` (currently German).
func L(_ key: String) -> String {
    Bundle.main.localizedString(forKey: key, value: key, table: nil)
}

/// Localized format string, e.g. `L("Hold %@", "Sym")`.
func L(_ key: String, _ args: CVarArg...) -> String {
    String(format: L(key), arguments: args)
}

enum Formatting {
    /// "2nd" in English, "2." in German.
    static func ordinal(_ n: Int) -> String {
        let f = NumberFormatter()
        f.numberStyle = .ordinal
        f.locale = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return f.string(from: n as NSNumber) ?? "\(n)."
    }

    /// "14:02" or "18.12., 14:02" in the user's locale.
    static func time(_ date: Date, withDay: Bool) -> String {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(withDay ? "dMMMHHmm" : "HHmm")
        return f.string(from: date)
    }
}

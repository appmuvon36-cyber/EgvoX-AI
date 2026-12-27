import Foundation
import Observation

enum AppLanguage: String, CaseIterable, Sendable {
    case en, id

    private static let key = "language"

    var locale: Locale { Locale(identifier: rawValue) }
    var nameKey: CaptureStringKey { self == .en ? .settingsLanguageEn : .settingsLanguageId }

    /// The user's choice, or the first supported language of the phone. English is the fallback.
    static var saved: AppLanguage {
        if let choice = UserDefaults.standard.string(forKey: key).flatMap(AppLanguage.init) { return choice }
        return Bundle.preferredLocalizations(from: allCases.map(\.rawValue)).first.flatMap(AppLanguage.init) ?? .en
    }

    func save() { UserDefaults.standard.set(rawValue, forKey: Self.key) }

    func text(_ key: CaptureStringKey, _ arguments: String...) -> String {
        let bundle = Bundle.main.path(forResource: rawValue, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
        let format = bundle.localizedString(forKey: key.rawValue, value: nil, table: nil)
        return arguments.isEmpty ? format : String(format: format, locale: locale, arguments: arguments)
    }
}

/// The language can change while the app is open, so views read it from the environment.
@MainActor
@Observable
final class LanguageSettings {
    var current = AppLanguage.saved { didSet { current.save() } }

    func callAsFunction(_ key: CaptureStringKey) -> String { current.text(key) }
    func callAsFunction(_ key: CaptureStringKey, _ argument: String) -> String { current.text(key, argument) }
    func callAsFunction(_ key: CaptureStringKey, _ first: String, _ second: String) -> String { current.text(key, first, second) }
}

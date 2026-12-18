import SwiftUI

enum Language {
    static let preference = "LocopusLanguage"
    static func resolve(_ choice: String, preferred: [String]) -> String {
        if ["en", "ru"].contains(choice) { return choice }
        for value in preferred {
            let language = Locale(identifier: value).language.languageCode?.identifier
            if let language, ["ru", "en"].contains(language) { return language }
        }
        return "ru"
    }
    static var code: String {
        resolve(UserDefaults.standard.string(forKey: preference) ?? "system", preferred: Locale.preferredLanguages)
    }
    static var locale: Locale { Locale(identifier: code) }
    static let bundles: [String: Bundle] = ["ru", "en"].reduce(into: [:]) { result, language in
        if let url = Bundle.main.resourceURL?.appendingPathComponent(language + ".lproj") {
            result[language] = Bundle(url: url)
        }
    }
    static var resources: Bundle { bundles[code] ?? Bundle.main }
}

func tr(_ key: String, _ values: CVarArg...) -> String {
    let format = Language.resources.localizedString(forKey: key, value: nil, table: nil)
    return values.isEmpty ? format : String(format: format, locale: Language.locale, arguments: values)
}

struct LanguagePicker: View {
    @AppStorage(Language.preference) private var choice = "system"
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "globe").foregroundStyle(.secondary)
            Picker(tr("language"), selection: $choice) {
                Text(tr("language.system")).tag("system")
                Text(verbatim: "Русский").tag("ru")
                Text(verbatim: "English").tag("en")
            }.labelsHidden().frame(width: 146)
        }.help(tr("language"))
    }
}

// Refresh the AppKit title when the language changes after the window was created.
struct WindowTitle: NSViewRepresentable {
    let title: String
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { [weak nsView] in
            if let window = nsView?.window, window.title != title { window.title = title }
        }
    }
}

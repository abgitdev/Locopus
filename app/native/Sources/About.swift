import SwiftUI

struct AboutLocopus: View {
    let bundle: Bundle
    @State private var showLicenses = false

    static let supportURL = URL(string: "https://ko-fi.com/abgitdev")!

    static func projectURL(in bundle: Bundle) -> URL? {
        guard let repository = bundle.object(forInfoDictionaryKey: "LocopusRepository") as? String else { return nil }
        return URL(string: "https://github.com/" + repository)
    }

    static func licenses(in bundle: Bundle) throws -> [String] {
        try ["LICENSE", "THIRD_PARTY_NOTICES.md"].map { file in
            guard let url = bundle.url(forResource: file, withExtension: nil) else {
                throw CocoaError(.fileNoSuchFile)
            }
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    var body: some View {
        VStack(spacing: 12) {
            AppIcon()
            Text(tr("app.name")).font(.title.bold())
            if let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
               let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String {
                Text(tr("about.version", version, build)).foregroundStyle(.secondary)
            }
            if let url = Self.projectURL(in: bundle) {
                Link(tr("about.project"), destination: url)
            }
            Button(tr("about.licenses")) { showLicenses = true }
            Link(tr("support"), destination: Self.supportURL)
        }
        .padding(28)
        .frame(minWidth: 320)
        .sheet(isPresented: $showLicenses) {
            VStack(alignment: .leading, spacing: 16) {
                Text(tr("about.licenses")).font(.headline)
                ScrollView {
                    if let documents = try? Self.licenses(in: bundle) {
                        Text(verbatim: documents.joined(separator: "\n\n"))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text(tr("about.licenses.unavailable"))
                    }
                }
                Button(tr("close")) { showLicenses = false }
                    .keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(24)
            .frame(width: 560, height: 420)
        }
    }
}

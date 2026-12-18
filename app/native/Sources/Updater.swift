import AppKit
import Foundation

struct UpdateSource {
    let repository: String
    let key: Data
    let build: Int

    struct GitHubRelease: Decodable {
        let tag_name: String
        let body: String?
        struct Asset: Decodable { let name: String }
        let assets: [Asset]?
    }

    enum Offer {
        case current
        case manual(String, URL)
        case signed(VerifiedRelease, String)
    }

    static func bundled() throws -> Self {
        guard let repo = Bundle.main.infoDictionary?["LocopusRepository"] as? String,
              let string = Bundle.main.infoDictionary?["CFBundleVersion"] as? String,
              let build = Int(string), let url = Bundle.main.url(forResource: "UpdateKey", withExtension: "pub"),
              let bytes = try? Data(contentsOf: url), bytes.count == 32 else { throw UpdateFailure.invalid }
        return Self(repository: repo, key: bytes, build: build)
    }

    func fetch(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 35)
        request.setValue("Locopus/\(build)", forHTTPHeaderField: "User-Agent")
        let (stream, response) = try await URLSession.shared.bytes(for: request)
        guard let http = response as? HTTPURLResponse, response.url?.scheme == "https" else { throw UpdateFailure.invalid }
        if http.statusCode == 404 { throw UpdateFailure.unavailable }
        guard http.statusCode == 200, response.expectedContentLength <= limit else { throw UpdateFailure.download }
        var data = Data()
        for try await byte in stream {
            if data.count % 65536 == 0 { try Task.checkCancellation() }
            guard data.count < limit else { throw UpdateFailure.invalid }
            data.append(byte)
        }
        return data
    }

    func asset(tag: String, name: String) throws -> URL {
        guard tag.range(of: #"^v[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              let url = URL(string: "https://github.com/\(repository)/releases/download/\(tag)/\(name)") else {
            throw UpdateFailure.invalid
        }
        return url
    }

    func check(installed: String) async throws -> Offer {
        guard let api = URL(string: "https://api.github.com/repos/\(repository)/releases/latest") else {
            throw UpdateFailure.invalid
        }
        let release = try JSONDecoder().decode(GitHubRelease.self, from: await fetch(api, limit: 524288))
        return try await offer(release, installed: installed)
    }

    func offer(_ release: GitHubRelease, installed: String) async throws -> Offer {
        let tag = release.tag_name
        let metadataURL = try asset(tag: tag, name: "update.json")
        let version = String(tag.dropFirst())
        let names = Set((release.assets ?? []).map(\.name))
        // A disk image is manual only. Never fall back after a failed signature check.
        if names.contains("Locopus-\(version).dmg"),
           !names.contains("update.json"), !names.contains("update.sig"),
           !names.contains(where: { $0.hasSuffix(".zip") }) {
            guard version.compare(installed, options: .numeric) == .orderedDescending else { return .current }
            guard let page = URL(string: "https://github.com/\(repository)/releases/tag/\(tag)") else {
                throw UpdateFailure.invalid
            }
            return .manual(version, page)
        }
        let metadata = try await fetch(metadataURL, limit: 16384)
        let signatures = try await fetch(asset(tag: tag, name: "update.sig"), limit: 128)
        let verified = try VerifiedRelease(json: metadata, signatures: signatures, publicKey: key, repository: repository, tag: tag)
        return .signed(verified, String((release.body ?? "").prefix(12000)))
    }
}

@MainActor
final class Updater: ObservableObject {
    enum Phase: String { case checking, available, manual, current, download, verify, prepare, restart, done, failure }
    @Published var phase: Phase = .checking
    @Published var version = ""
    @Published var releasePage: URL?
    @Published var notes = ""
    @Published var error: UpdateFailure?
    var task: Task<Void, Never>?
    private var release: VerifiedRelease?
    private var generation = UUID()
    var locked: Bool { phase == .restart || phase == .done }

    func cancel() {
        guard !locked else { return }
        generation = UUID()
        task?.cancel()
    }

    func check() {
        cancel()
        let ticket = generation
        phase = .checking
        release = nil
        releasePage = nil
        error = nil
        task = Task {
            do {
                let source = try UpdateSource.bundled()
                guard let installed = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String else {
                    throw UpdateFailure.invalid
                }
                let offer = try await source.check(installed: installed)
                guard ticket == generation else { return }
                switch offer {
                case .current: phase = .current
                case .manual(let newVersion, let page):
                    version = newVersion
                    releasePage = page
                    phase = .manual
                case .signed(let value, let body):
                    release = value
                    notes = body
                    version = value.manifest.version
                    phase = value.manifest.build > source.build ? .available : .current
                }
            } catch { if ticket == generation { fail(error) } }
        }
    }

    private func fail(_ reason: Error) {
        if let known = reason as? UpdateFailure { error = known }
        else if let network = reason as? URLError, [.notConnectedToInternet,.cannotFindHost,.networkConnectionLost,.timedOut,.cannotConnectToHost].contains(network.code) { error = .offline }
        else { error = .download }
        phase = .failure
    }

    func install(cli: LocalCLI) {
        guard phase == .available, let release else { return }
        let ticket = generation
        phase = .download
        task = Task {
            var workspace: URL?
            defer { if let workspace { try? FileManager.default.removeItem(at: workspace) } }
            do {
                guard SetupSession.installed else { throw UpdateFailure.installation }
                let source = try UpdateSource.bundled()
                let item = release.manifest
                let status = try await cli.snapshot()
                guard !status.active, status.windows == 0 else { throw UpdateFailure.busy }
                let archive = try await source.fetch(source.asset(tag: item.tag, name: item.archive), limit: item.bytes)
                try Task.checkCancellation()
                phase = .verify
                let tx = try UpdateTransaction(target: Bundle.main.bundleURL, release: release, currentBuild: source.build)
                workspace = tx.workspace
                try await Task.detached { try tx.prepare(archive) }.value
                try Task.checkCancellation()
                phase = .prepare
                let before = try await cli.snapshot()
                guard !before.active, before.windows == 0 else { throw UpdateFailure.busy }
                try Task.checkCancellation()
                phase = .restart
                try await tx.apply { target, folder in
                    try await Self.launch(target, workspace: folder, build: item.build)
                }
                phase = .done
                try? FileManager.default.removeItem(at: tx.workspace)
                workspace = nil
                NSApp.terminate(nil)
            } catch {
                if (error as? UpdateFailure) == .recovery { workspace = nil }
                if ticket == generation { fail(error) }
            }
        }
    }

    static func launch(_ app: URL, workspace: URL, build: Int) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.environment = ["LOCOPUS_STARTUP_TOKEN":String(workspace.lastPathComponent.dropFirst(".locopus-".count))]
        let process = try await NSWorkspace.shared.openApplication(at: app, configuration: configuration)
        let receipt = workspace.appendingPathComponent("ready")
        for _ in 0..<150 {
            if process.isTerminated { break }
            if (try? Data(contentsOf: receipt)) == Data(String(build).utf8) { return }
            try await Task.sleep(nanoseconds: 200_000_000)
        }
        process.terminate()
        throw UpdateFailure.rolledBack
    }
}

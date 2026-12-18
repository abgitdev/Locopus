import Foundation
import CryptoKit
import Darwin

enum UpdateFailure: String, Error {
    case offline, unavailable, invalid, busy, installation, rolledBack, recovery, download, noAccess
}

struct UpdateManifest: Codable, Equatable, Sendable {
    let schema: Int
    let version: String
    let build: Int
    let bytes: Int
    let sha256: String
    let archive: String
    let repository: String

    var tag: String { "v" + version }
    static func digest(_ file: Data) -> String {
        SHA256.hash(data: file).map { String(format: "%02x", $0) }.joined()
    }
}

struct VerifiedRelease: Sendable {
    let manifest: UpdateManifest
    let publicKey: Data
    private let signature: Data

    init(json: Data, signatures: Data, publicKey: Data, repository: String, tag: String) throws {
        guard json.count <= 16384, signatures.count == 128,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signatures.prefix(64), for: json),
              let item = try? JSONDecoder().decode(UpdateManifest.self, from: json),
              item.schema == 1, item.repository == repository, item.tag == tag, item.build > 0,
              (1...100_000_000).contains(item.bytes),
              item.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil,
              item.archive == "Locopus-build\(item.build).zip", item.sha256.count == 64
        else { throw UpdateFailure.invalid }
        self.publicKey = publicKey
        signature = signatures.suffix(64)
        manifest = item
    }

    func verify(_ data: Data) throws {
        guard data.count == manifest.bytes, UpdateManifest.digest(data) == manifest.sha256,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: publicKey),
              key.isValidSignature(signature, for: data) else { throw UpdateFailure.invalid }
    }
}

// Keep the old app in the same file system until the new process acknowledges startup.
struct UpdateTransaction: Sendable {
    let target: URL
    let workspace: URL
    let release: VerifiedRelease
    let currentBuild: Int
    var candidate: URL { workspace.appendingPathComponent("Locopus.app") }
    private static let fm = FileManager.default

    init(target: URL, release: VerifiedRelease, currentBuild: Int) throws {
        guard release.manifest.build > currentBuild, target.lastPathComponent == "Locopus.app",
              target.standardizedFileURL.path == target.resolvingSymlinksInPath().path,
              Self.fm.fileExists(atPath: target.path) else { throw UpdateFailure.invalid }
        self.target = target
        self.release = release
        self.currentBuild = currentBuild
        workspace = target.deletingLastPathComponent().appendingPathComponent(".locopus-" + UUID().uuidString)
        do {
            try Self.fm.createDirectory(at: workspace, withIntermediateDirectories: false,
                                        attributes: [.posixPermissions: 0o700])
        } catch { throw UpdateFailure.noAccess }
    }

    static func tool(_ path: String, _ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        p.environment = ["PATH":"/usr/bin:/bin:/usr/sbin:/sbin"]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw UpdateFailure.invalid }
    }

    func check(_ app: URL) throws {
        let contents = app.appendingPathComponent("Contents")
        let info = try Data(contentsOf: contents.appendingPathComponent("Info.plist"))
        let values = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String:Any]
        let cli = release.manifest.build < 11 ? "qwen4" : "locopus"
        guard values?["CFBundleIdentifier"] as? String == "local.locopus.desktop",
              values?["CFBundleVersion"] as? String == String(release.manifest.build),
              values?["CFBundleShortVersionString"] as? String == release.manifest.version,
              values?["LocopusRepository"] as? String == release.manifest.repository,
              try Data(contentsOf: contents.appendingPathComponent("Resources/UpdateKey.pub")) == release.publicKey,
              Self.fm.isExecutableFile(atPath: contents.appendingPathComponent("MacOS/Locopus").path),
              Self.fm.isExecutableFile(atPath: contents.appendingPathComponent("Resources/Tools/bin/\(cli)").path)
        else { throw UpdateFailure.invalid }
        try Self.tool("/usr/bin/codesign", ["--verify","--deep","--strict",app.path])
        try Self.tool("/bin/bash", ["-n",contents.appendingPathComponent("Resources/Tools/lib/install.sh").path])
    }

    func prepare(_ archive: Data) throws {
        try release.verify(archive)
        let file = workspace.appendingPathComponent("payload.zip")
        try archive.write(to: file, options: .withoutOverwriting)
        try Self.tool("/usr/bin/ditto", ["-x","-k",file.path,workspace.path])
        try Self.fm.removeItem(at: file)
        guard try Self.fm.contentsOfDirectory(atPath: workspace.path) == ["Locopus.app"] else { throw UpdateFailure.invalid }
        guard let files = Self.fm.enumerator(at: candidate, includingPropertiesForKeys: [.isSymbolicLinkKey]) else {
            throw UpdateFailure.invalid
        }
        for case let file as URL in files {
            if try file.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == true { throw UpdateFailure.invalid }
        }
        try check(candidate)
    }

    private func swap() throws {
        guard renamex_np(target.path, candidate.path, UInt32(RENAME_SWAP)) == 0 else { throw UpdateFailure.installation }
    }

    func apply(launch: (URL, URL) async throws -> Void) async throws {
        try check(candidate)
        let previous = try Data(contentsOf: target.appendingPathComponent("Contents/Info.plist"))
        let info = try PropertyListSerialization.propertyList(from: previous, format: nil) as? [String:Any]
        guard info?["CFBundleVersion"] as? String == String(currentBuild),
              info?["CFBundleIdentifier"] as? String == "local.locopus.desktop" else { throw UpdateFailure.invalid }
        try swap()
        do {
            try check(target)
            try await launch(target, workspace)
        } catch {
            do { try swap() } catch { throw UpdateFailure.recovery }
            throw UpdateFailure.rolledBack
        }
    }

    static func acknowledge() {
        guard let code = ProcessInfo.processInfo.environment["LOCOPUS_STARTUP_TOKEN"],
              let nonce = UUID(uuidString: code),
              let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String else { return }
        let folder = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent(".locopus-" + nonce.uuidString)
        guard folder.path == folder.resolvingSymlinksInPath().path else { return }
        try? Data(build.utf8).write(to: folder.appendingPathComponent("ready"), options: .withoutOverwriting)
    }
}

import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Positive list only. Raw configuration, transcripts and credentials never enter this document.
struct PreferencesCopy: Codable {
    let version: Int
    let created: Date
    let engine: String
    let omlxMTP: String?
    let omlxConcurrent: Int?
    let permission: String
    let port: Int
    let context: String
    let memory: String
    let recent: [String]

    init(_ status: Snapshot, recent: [String]) {
        version = 1
        created = Date()
        engine = status.engine
        omlxMTP = status.omlxMTP
        omlxConcurrent = status.omlxConcurrent
        permission = status.permission
        port = status.port
        context = status.context
        memory = status.limit
        self.recent = Array(recent.prefix(10))
    }

    func validate() throws {
        guard version == 1, Engine(rawValue: engine) != nil,
              omlxMTP.map(LightningDepth.modes.contains) ?? true,
              omlxConcurrent.map({ (1...8).contains($0) }) ?? true,
              SessionDraft.modes.contains(permission),
              (1024...65535).contains(port), recent.count <= 10,
              recent.allSatisfy({ $0.hasPrefix("/") && !$0.contains(where: { $0.isNewline || $0.asciiValue == 0 }) }),
              memory == "auto" || MemoryLimit.range.contains(Int(memory) ?? 0),
              ContextSize.tokens(context) != nil
        else { throw CocoaError(.fileReadCorruptFile) }
    }

    static func read(_ url: URL) throws -> Self {
        let metadata = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard metadata.isRegularFile == true, metadata.isSymbolicLink != true,
              let bytes = metadata.fileSize, bytes < 131072 else { throw CocoaError(.fileReadCorruptFile) }
        let copy = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        try copy.validate()
        return copy
    }

    static func discover(in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.lastPathComponent.hasPrefix("Locopus-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .first { (try? read($0)) != nil }
    }

    func save(in folder: URL) throws {
        try validate()
        let folder = folder.resolvingSymlinksInPath().standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard !folder.pathComponents.contains(where: { $0.lowercased().hasSuffix(".app") }) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        for path in ["Library/Application Support/Locopus", "Library/Logs/Locopus"] {
            let root = home.appendingPathComponent(path).resolvingSymlinksInPath().path
            if folder.path == root || folder.path.hasPrefix(root + "/") { throw CocoaError(.fileWriteNoPermission) }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = folder.appendingPathComponent("Locopus-\(Int(created.timeIntervalSince1970)).json")
        let data = try JSONEncoder().encode(self)
        guard data.count < 131072 else { throw CocoaError(.fileWriteUnknown) }
        try data.write(to: url, options: .withoutOverwriting)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        guard try Data(contentsOf: url) == data else { throw CocoaError(.fileWriteUnknown) }
    }

    func restore(using cli: LocalCLI) async throws {
        try validate()
        let current = try await cli.snapshot()
        guard !current.active && current.windows == 0,
              Engine(rawValue: engine)?.supports(gguf: current.isGGUF, mtp: current.mtp,
                                                splashSupported: current.splashFits) == true else {
            throw LocalCLI.Failure(kind: "restore")
        }
        // Never restore elevated access silently.
        let safeMode = permission == "bypassPermissions" ? "default" : permission
        let depth = omlxMTP.map { ["--omlx-mtp", $0] } ?? []
        let jobs = omlxConcurrent.map { ["--omlx-concurrent", String($0)] } ?? []
        _ = try await cli.run(["restore-settings",String(port),engine,safeMode,context,memory] + depth + jobs + recent)
    }
}

extension Desktop {
    static var defaultBackup: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Locopus Backup")
    }

    func restore() {
        let picker = NSOpenPanel()
        picker.allowedContentTypes = [.json]
        picker.directoryURL = Self.defaultBackup
        picker.prompt = tr("restore")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        let dialog = NSAlert()
        dialog.messageText = tr("restore.confirm")
        dialog.informativeText = tr("restore.info")
        dialog.addButton(withTitle: tr("cancel"))
        dialog.addButton(withTitle: tr("restore"))
        guard dialog.runModal() == .alertSecondButtonReturn else { return }
        Task {
            working = true
            revision += 1
            do {
                let saved = try PreferencesCopy.read(url)
                try await saved.restore(using: cli)
                working = false
                await refresh(projectList: true)
                feedback = tr("restore.done")
            } catch { working = false; feedback = tr("restore.error") }
        }
    }
}

struct RemovalCompletion {
    // Keep the rendered language available after the app bundle and preferences move to Trash.
    let appName = tr("app.name")
    let caption = tr("desktop.caption")
    let title = tr("remove.title")
    let message = tr("remove.done")
    let detail = tr("remove.done.detail")
    let close = tr("close")
}

struct RemovalView: View {
    @ObservedObject var desktop: Desktop
    @State private var backup = false
    @State private var purge = false
    #if RENDER_TEST
    @State private var programs = ["splash","llama-server","omlx","claude"]
    #else
    @State private var programs: [String] = []
    #endif
    @State private var selected = Set<String>()
    func name(_ program: String) -> String {
        ["splash": "Splash", "llama-server": "llama.cpp", "omlx": "oMLX"][program] ?? tr("remove.claude")
    }
    var warning: String {
        let text = tr("remove.confirm.data") + "\n\n" + tr(backup ? "remove.backup.scope" : "remove.nocopy")
        if selected.isEmpty { return text }
        return text + "\n\n" + selected.sorted().map(name).joined(separator: ", ") + "\n" + tr("remove.warning")
    }
    @State private var confirmed = false
    @State private var completion: RemovalCompletion?
    @State private var destination = Desktop.defaultBackup
    @State private var issue: String?
    @State private var issueDetail: String?

    init(desktop: Desktop, completion: RemovalCompletion? = nil) {
        self.desktop = desktop
        self._completion = State(initialValue: completion)
    }

    var body: some View {
        let title = completion?.title ?? tr("remove.title")
        VStack(spacing: 0) {
            HStack {
                Brand(name: completion?.appName ?? tr("app.name"), caption: completion?.caption ?? tr("desktop.caption"))
                Spacer()
                Text(title).foregroundStyle(.secondary)
            }.padding(.horizontal, 24).frame(height: 64)
            Divider()
            if let completion {
                VStack(spacing: 12) {
                    Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.green)
                    Text(completion.message).font(.title.bold())
                    Text(completion.detail).font(.callout).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }.frame(maxWidth: 500)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                AdaptiveScroll { options }
            }
            Divider()
            HStack {
                Spacer()
                if let completion {
                    Button(completion.close) { NSApp.terminate(nil) }
                } else {
                    Button(tr("cancel")) { desktop.removal = false }
                    Button(tr("remove.action")) { confirmed = true }.buttonStyle(.borderedProminent).tint(.red)
                }
            }.padding(.horizontal, 24).frame(height: 54)
        }.frame(width: 880, height: 590)
        .background(WindowTitle(title: title))
        .task {
            guard completion == nil else { return }
            if let inventory = try? await desktop.cli.text(["program-list"]) {
                programs = inventory.split(separator: "\n").map(String.init)
                if let owned = try? await desktop.cli.text(["program-list", "--owned"]) {
                    selected = Set(owned.split(separator: "\n").map(String.init)).intersection(programs)
                }
            }
        }
        .alert(tr("remove.confirm"), isPresented: $confirmed) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr(selected.isEmpty ? "remove.action" : "remove.sharedConfirm"), role: .destructive) { remove() }
        } message: { Text(warning) }
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 9) {
            Tile {
                Label(tr("remove.items"), systemImage: "trash").font(.headline)
                Text(tr("remove.contents")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Divider()
                Label(tr("remove.keep"), systemImage: "checkmark.circle").font(.headline).foregroundStyle(.green)
                Text(tr("remove.keep.contents")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !desktop.snapshot.model_path.isEmpty {
                    Text(abbreviated(desktop.snapshot.model_path)).font(.callout).lineLimit(1).truncationMode(.middle)
                        .help(desktop.snapshot.model_path)
                }
            }
            Toggle(tr("remove.purge"), isOn: $purge)
            if !programs.isEmpty {
                Text(tr("remove.programs")).font(.headline)
                HStack(spacing: 14) {
                    ForEach(programs, id: \.self) { id in
                        Toggle(name(id), isOn: Binding(get: { selected.contains(id) }, set: {
                            if $0 { selected.insert(id) } else { selected.remove(id) }
                        }))
                    }
                }
                Text(tr(selected.isEmpty ? "remove.shared" : "remove.warning"))
                    .foregroundStyle(selected.isEmpty ? Color.secondary : .orange)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Toggle(tr("remove.backup"), isOn: $backup)
            if backup {
                Text(tr("remove.backup.scope")).font(.callout).foregroundStyle(.secondary)
                HStack {
                    Text(abbreviated(destination.path)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button(tr("change")) {
                        let panel = NSOpenPanel()
                        panel.canChooseDirectories = true
                        panel.canChooseFiles = false
                        panel.canCreateDirectories = true
                        if panel.runModal() == .OK, let folder = panel.url { destination = folder }
                    }
                }.foregroundStyle(.secondary)
            }
            Text(tr(issue ?? "remove.note")).font(.callout).foregroundStyle(issue == nil ? Color.secondary : .red)
                .fixedSize(horizontal: false, vertical: true)
            if let issueDetail, issue != nil {
                Text(issueDetail).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.frame(width: 580).padding(.vertical, 18).frame(maxWidth: .infinity)
    }

    func remove() {
        let completedCopy = RemovalCompletion()
        issueDetail = nil
        desktop.working = true
        desktop.revision += 1
        Task {
            defer { desktop.working = false }
            do {
                while desktop.updating { try await Task.sleep(nanoseconds: 50_000_000) }
                let status = try await desktop.cli.snapshot()
                guard status.windows == 0 else { issue = "remove.active"; return }
                if status.active { _ = try await desktop.cli.run(["stop-idle"]) }
                if backup {
                    let paths = try await desktop.cli.text(["recent"]).split(separator: "\n").map(String.init)
                    do { try PreferencesCopy(status, recent: paths).save(in: destination) }
                    catch { issue = "remove.backupError"; return }
                }
                let options = (purge ? ["--purge"] : []) + selected.sorted().map { "--remove-" + $0 }
                let data = try await desktop.cli.run(["--json","--yes"] + options, removal: true)
                var stream = ProgressStream(.uninstall)
                for line in data.split(separator: 10) { try stream.receive(Data(line)) }
                try stream.verifyExit(0)
                completion = completedCopy
                if let id = Bundle.main.bundleIdentifier, id == "local.locopus.desktop" {
                    UserDefaults.standard.removePersistentDomain(forName: id)
                }
            } catch let failure as LocalCLI.Failure {
                if failure.kind == "PROGRAMS" || failure.kind == "PROGRAMS_CHECK" {
                    issue = failure.kind == "PROGRAMS" ? "remove.programError" : "remove.programCheck"
                    issueDetail = failure.detail
                    selected.removeAll()
                    if let inventory = try? await desktop.cli.text(["program-list"]) {
                        programs = inventory.split(separator: "\n").map(String.init)
                    }
                    return
                }
                switch failure.kind {
                case "ACTIVE": issue = "remove.active"
                case "ROLLBACK": issue = "remove.rollbackError"
                default: issue = "remove.error"
                }
            } catch { issue = "remove.error" }
        }
    }
}

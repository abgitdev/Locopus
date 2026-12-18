import Foundation
import AppKit

@MainActor
final class SetupSession: ObservableObject {
    enum Page: Int { case mac, model, install, done }
    @Published var page: Page = .mac
    @Published var models = [ModelChoice]()
    @Published var choice: ModelChoice?
    @Published var engine: Engine = .splash
    @Published var omlxMTP = "auto"
    @Published var omlxTrusted = false
    private(set) var reconfiguring = false
    private var requestedEngine: Engine?
    private var recommendedPath: String?
    @Published var searching = false
    @Published var stopping = false
    @Published var issue: String?
    @Published var progress = ProgressStream(.install)
    private var process: Process?
    private var revision = 0
    private var appURL: URL?
    @Published var showDesktop = false
    static var installed: Bool {
        let path = Bundle.main.bundleURL.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(fileURLWithPath: "/Applications"), home.appendingPathComponent("Applications")]
            .contains { $0.appendingPathComponent("Locopus.app").path == path.path }
    }
    static var needsInstallation: Bool {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Locopus/config.env")
        let marker = file.deletingLastPathComponent().appendingPathComponent("installation.complete")
        return !installed || !FileManager.default.fileExists(atPath: file.path)
            || !FileManager.default.fileExists(atPath: marker.path)
    }
    @Published private(set) var checkingMac = true
    private(set) var mac: MacInfo?
    let root: URL
    let environment: [String: String]?
    var active: Bool { process != nil }
    var recommendedEngine: Engine {
        if mac?.splashSupported == true { return .splash }
        return choice?.format == "mlx" && mac?.omlxAvailable == true ? .omlx : .llama
    }
    var canInstall: Bool {
        guard let choice else { return false }
        return !active && mac?.supported == true && availableEngines(for: choice).contains(engine)
    }

    init(root: URL? = nil, environment: [String: String]? = nil) {
        let tools = Bundle.main.resourceURL!.appendingPathComponent("Tools")
        let inBundle = FileManager.default.fileExists(atPath: tools.appendingPathComponent(".locopus-bundle").path)
        self.root = root ?? (inBundle ? tools : Bundle.main.bundleURL.deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent())
        self.environment = environment ?? ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("QWEN4_") && !["BASH_ENV","ENV","SHELLOPTS","LOCOPUS_LANGUAGE","LOCOPUS_SETUP_CONFIG"].contains($0.key)
        }
    }

    func checkMac() async {
        guard checkingMac else { return }
        // Process.waitUntilExit pumps the run loop. Never run it during a SwiftUI update.
        let result = await Task.detached(priority: .userInitiated) { [root, environment] in
            MacInfo.read(root: root, environment: environment)
        }.value
        guard !Task.isCancelled, checkingMac else { return }
        mac = result
        engine = recommendedEngine
        checkingMac = false
    }

    func availableEngines(for item: ModelChoice) -> [Engine] {
        Engine.allCases.filter {
            ($0 != .omlx || mac?.omlxAvailable == true) &&
            $0.supports(gguf: item.format == "gguf", mtp: item.mtp, splashSupported: mac?.splashSupported == true)
        }
    }

    func select(_ item: ModelChoice, keepingEngine: Bool = false) {
        let preferred = requestedEngine ?? (keepingEngine ? engine : Engine(rawValue: item.engine) ?? recommendedEngine)
        choice = item
        omlxMTP = item.omlxMTP ?? "auto"
        omlxTrusted = item.omlxTrusted == true
        engine = availableEngines(for: item).contains(preferred) ? preferred : recommendedEngine
        requestedEngine = nil
        issue = nil
    }

    var recommendsChoice: Bool { choice != nil && choice?.path == recommendedPath }

    func configureEngine(_ engine: Engine, modelPath: String) {
        reconfiguring = true
        requestedEngine = engine
        search(URL(fileURLWithPath: modelPath))
    }

    func stop() {
        guard let process, process.isRunning else { return }
        stopping = true
        let pid = process.processIdentifier
        if pid > 1 && getpgid(pid) == pid { kill(-pid, SIGTERM) }
        else { process.terminate() }
    }

    func back() {
        if page == .model {
            revision += 1
            stop()
            process = nil
            stopping = false
            searching = false
            page = .mac
        } else {
            page = .model
        }
        issue = nil
    }

    func search(_ file: URL? = nil) {
        page = .model
        choice = nil
        models = []
        recommendedPath = nil
        searching = true
        run(file.map { ["--check-model-json", $0.path] } ?? ["--models-json"], installing: false)
    }

    func install() {
        guard let choice, canInstall else { return }
        progress = ProgressStream(.install)
        page = .install
        var arguments = ["--json", "--model", choice.path, "--engine", engine.rawValue]
        if engine == .omlx {
            arguments += ["--omlx-mtp", omlxMTP, "--omlx-trust", omlxTrusted ? "on" : "off"]
        }
        if reconfiguring { arguments += ["--apps-dir", Bundle.main.bundleURL.deletingLastPathComponent().path] }
        run(arguments, installing: true)
    }

    private func run(_ arguments: [String], installing: Bool) {
        stop()
        revision += 1
        let ticket = revision
        issue = nil
        stopping = false
        let task = Process()
        let pipe = Pipe()
        task.currentDirectoryURL = root
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [root.appendingPathComponent("lib/install.sh").path] + arguments
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        task.environment = environment?.merging(["LOCOPUS_LANGUAGE": Language.code]) { explicit, _ in explicit }
        process = task
        do {
            guard FileManager.default.isReadableFile(atPath: task.arguments![0]) else {
                throw CocoaError(.fileNoSuchFile)
            }
            try task.run()
        } catch {
            process = nil
            searching = false
            issue = "SCRIPT"
            return
        }
        Task {
            var invalid = false
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    guard ticket == revision, !invalid else { continue }
                    do {
                        if installing {
                            try progress.receive(Data(line.utf8))
                        } else {
                            let item = try JSONDecoder().decode(ModelChoice.self, from: Data(line.utf8))
                            if arguments.first == "--models-json", availableEngines(for: item).isEmpty { continue }
                            if !models.contains(item) { models.append(item) }
                        }
                    } catch {
                        invalid = true
                        if task.isRunning { task.terminate() }
                    }
                }
            } catch { invalid = true }
            let status = await Task.detached {
                task.waitUntilExit()
                return task.terminationStatus
            }.value
            guard ticket == revision else { return }
            process = nil
            searching = false
            defer { stopping = false }
            if stopping { issue = "CANCELLED"; return }
            if invalid { issue = "STREAM"; return }
            if installing {
                guard (try? progress.verifyExit(status)) != nil,
                      let path = progress.last?.params["application"] else {
                    issue = progress.last?.errorCode ?? "STREAM"
                    return
                }
                appURL = URL(fileURLWithPath: path)
                page = .done
            } else if let first = models.first, status == 0 ||
                        (arguments.first == "--models-json" && (3...5).contains(status)) {
                let configured = models.first { $0.configured == true }
                let candidates = models.filter { $0.network != true }
                let starter = (candidates.isEmpty ? models : candidates).min { $0.bytes < $1.bytes } ?? first
                if arguments.first == "--models-json", configured == nil, models.count > 1 {
                    recommendedPath = starter.path
                }
                select(configured ?? starter)
                if status != 0 { issue = Self.searchError(status) }
            } else {
                issue = arguments.first == "--models-json" ? Self.searchError(status) : "MODEL"
            }
        }
    }

    private static func searchError(_ status: Int32) -> String {
        switch status {
        case 0: return "EMPTY"
        case 3: return "SEARCH_UNAVAILABLE"
        case 4: return "SEARCH_TIMEOUT"
        case 5: return "SEARCH_INCOMPLETE"
        default: return "SCRIPT"
        }
    }

    var installedCLI: LocalCLI {
        LocalCLI(executable: appURL?.appendingPathComponent("Contents/Resources/Tools/bin/locopus"), environment: environment)
    }

    func launch() {
        guard let appURL else { return }
        if appURL.standardizedFileURL.path == Bundle.main.bundleURL.standardizedFileURL.path {
            showDesktop = true
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { app, _ in
            Task { @MainActor in
                if app != nil { NSApp.terminate(nil) } else { self.issue = "LAUNCH" }
            }
        }
    }
}

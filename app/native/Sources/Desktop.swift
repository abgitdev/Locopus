import Foundation
import AppKit

struct PerformanceSample: Codable {
    var source: String
    var decode: Double
    var prefill: Double?
    var ttft: Double?
    var input: Int?
    var cached: Int?
    var output: Int?
    var clock: String?
    var cycleTokens: Double?
    var elapsedSeconds: Double?
    // oMLX logs total seconds to 0.01 s and decode throughput to 0.1 tok/s.
    // Suppress the estimate if rounding could move it by more than 0.15 s.
    var estimatedWait: Double? {
        guard source == "oMLX", let elapsedSeconds, elapsedSeconds.isFinite,
              let output, output > 0, decode.isFinite, decode > 0.05 else { return nil }
        let generation = Double(output) / decode
        let error = 0.005 + Double(output) / (decode - 0.05) - generation
        let estimate = elapsedSeconds - generation
        guard error <= 0.15, estimate > error else { return nil }
        return estimate
    }
    var averageRate: Double? {
        guard let output, output > 0, let elapsedSeconds, elapsedSeconds.isFinite, elapsedSeconds > 0 else { return nil }
        return Double(output) / elapsedSeconds
    }
}

struct SessionWindow: Codable, Identifiable {
    let pid: Int
    let folder: String
    let launchPermission: String?
    var id: Int { pid }
    var permissionLabel: String {
        launchPermission.map { tr("mode." + $0) } ?? tr("mode.window.unknown")
    }
}

enum StatusTone {
    case neutral, confirmed, warning
}

struct OMLXMemory: Codable {
    var mode: String?
    var residentGB, ceilingGB, mappedGB, metalCapGB, loadedGB: Double?

    var placement: String? {
        if mode == "resident" { return tr("omlx.ple.ram") }
        return mode == "mmap" ? tr("omlx.ple.ssd") : nil
    }
}

struct Snapshot: Codable {
    var version = 1
    var model_path = "", state = "loading", model = "unset"
    var port = 8000, engine = "splash", running_engine = "splash"
    var windows = 0, folders: [String] = []
    var sessions: [SessionWindow]?
    var sessionWindows: [SessionWindow] {
        sessions ?? folders.enumerated().map { SessionWindow(pid: -1 - $0.offset, folder: $0.element, launchPermission: nil) }
    }
    var rssKB = 0
    var samples: [PerformanceSample]?
    var mtpKind: String?
    var llamaAvailable: Bool?
    var splashAvailable: Bool?
    var splashTokenizerMissing: Bool?
    var omlxAvailable: Bool?
    // Set for models that need DFlash2 in oMLX: true once its files are ready.
    var omlxDFlash: Bool?
    func missing(_ engine: Engine) -> Bool {
        switch engine {
        case .splash: return splashAvailable == false
        case .omlx: return omlxAvailable == false
        case .llama, .mtp: return llamaAvailable == false
        }
    }
    // The model format an engine needs when the selected model has the other one.
    func neededFormat(_ engine: Engine) -> String? {
        guard model == "ok" else { return nil }
        switch engine {
        case .splash: return nil
        case .omlx: return mlx ? nil : "mlx"
        case .llama, .mtp: return mlx ? "gguf" : nil
        }
    }
    func needsSetup(_ engine: Engine) -> Bool {
        switch engine {
        case .splash: return missing(engine) || !draft || splashTokenizerMissing == true
        case .omlx: return missing(engine) || omlxDFlash == false
        case .llama, .mtp: return missing(engine)
        }
    }
    var omlxMTP: String?
    var omlxTrusted: Bool?
    var omlxNeedsCode: Bool?
    var omlxActive: Bool?
    var omlxPhase: String?
    var omlxMemory: OMLXMemory?
    var omlxConcurrent: Int?
    var runningJobs: Int? {
        guard running_engine == "omlx", let spec = runningSpeculation else { return nil }
        return spec.split(separator: ",").first(where: { $0.hasPrefix("jobs") }).flatMap { Int($0.dropFirst(4)) }
    }
    var lightningMode: String { omlxDFlash == true ? "dflash2" : mtpKind == "mlx" ? omlxMTP ?? "auto" : "off" }
    var lightningLabel: String { (omlxDFlash == true ? "" : "Lightning MTP · ") + LightningDepth.label(lightningMode) }
    var runningLightningLabel: String? {
        guard active, running_engine == "omlx", let flag = runningSpeculation?.split(separator: ",").first else { return nil }
        if flag == "dflash2" { return LightningDepth.label("dflash2") }
        guard flag.hasPrefix("lightning-") else { return nil }
        let mode = String(flag.dropFirst("lightning-".count))
        return LightningDepth.modes.contains(mode) ? "MTP " + LightningDepth.label(mode) : nil
    }

    private var omlxChanged: Bool {
        guard engine == "omlx", let runningSpeculation else { return false }
        let expected = (omlxDFlash == true ? "" : "lightning-") + lightningMode + (omlxTrusted == true ? ",trusted" : "")
        return runningSpeculation != expected + ",jobs" + String(omlxConcurrent ?? 1) + ",ram" + limit
    }
    var splashSupported: Bool?
    // False when Locopus knows no DFlash2 for the model.
    var splashModel: Bool?
    var splashFits: Bool { splashSupported != false && splashModel != false }
    var autostopMinutes: String?
    var highPriority: Bool?
    var family: String?
    var runningSpeculation: String?
    var mtpGenerated: Int?
    var mtpAccepted: Int?
    var mtpFailure: String?
    var running_model: String?
    var runningContext: String?
    var effectiveContext: Int?
    var draftAccepted: Int?
    var draftGenerated: Int?
    var dflashAccepted: Int?
    var dflashGenerated: Int?
    var runningVision: Bool?
    var visionRestartNeeded: Bool?
    // The installed llama.cpp does not know this model's picture format yet.
    var visionUnread: Bool?
    var serverPID: Int?
    var needsRestart: Bool {
        active && (running_engine != engine || omlxChanged || visionRestartNeeded == true ||
            (runningContext != nil && ContextSize.tokens(runningContext ?? "") != ContextSize.tokens(context)) ||
            (running_model?.isEmpty == false && running_model != model_path))
    }
    var draft = false, mtp = false, vision = false, mlx = false
    var permission = "inherit", context = "120K", limit = "auto"
    var claude = "missing", engine_bin = "missing", assist = "missing"
    var active: Bool {
        ["ready", "busy", "starting"].contains(state) ||
            (state == "failed" && running_engine == "omlx" && serverPID != nil)
    }
    var displayedModelPath: String {
        if active, let running_model, !running_model.isEmpty { return running_model }
        return model_path
    }
    var modelName: String { modelDisplayName(model_path) }
    var familyName: String { family ?? "Qwen4" }
    var isGGUF: Bool { !mlx && model == "ok" && model_path.lowercased().hasSuffix(".gguf") }
    var canUseMTP: Bool { isGGUF && mtp }
    var mtpSource: String { tr("mtp.source." + (mtpKind ?? (mtp ? "embedded" : "unknown"))) }

    private var runningMTP: Bool {
        guard running_engine == "mtp" || running_engine == "llama" else { return false }
        return runningSpeculation.map { $0.split(separator: ",").contains("draft-mtp") } ?? (running_engine == "mtp")
    }

    private func counted(_ accepted: Int?, _ generated: Int?) -> (text: String, tone: StatusTone)? {
        guard let accepted, let generated, generated > 0, (0...generated).contains(accepted) else { return nil }
        return (tr(accepted == 0 ? "runtime.count.zero" : "runtime.count.active",
                   accepted.formatted(.number.locale(Language.locale)),
                   generated.formatted(.number.locale(Language.locale))),
                accepted > 0 ? .confirmed : .neutral)
    }

    var mtpRuntime: (text: String, tone: StatusTone) {
        if state == "loading" { return (tr("runtime.pending"), .neutral) }
        if state == "foreign" { return (tr("dflash.runtime.foreign"), .warning) }
        if active {
            if running_engine == "omlx" {
                if state == "starting" { return (tr("mtp.runtime.loading"), .neutral) }
                let mode = runningSpeculation?.split(separator: ",").first.map(String.init) ?? ""
                if mode == "lightning-off" { return (tr("omlx.off"), .neutral) }
                if mode == "dflash2" { return counted(mtpAccepted, mtpGenerated) ?? (tr("dflash.runtime.wait"), .neutral) }
                switch omlxPhase {
                case "paused": return (tr("omlx.paused"), .neutral)
                case "probe": return (tr("omlx.probe"), .neutral)
                case "handoff": return (tr("omlx.handoff"), .neutral)
                case "fallback": return (tr("omlx.fallback"), .warning)
                case "batch": return (tr("omlx.batch"), .confirmed)
                case "active": return (tr("omlx.active"), .confirmed)
                default: break
                }
                if let accepted = mtpAccepted, let checked = mtpGenerated, checked > 0 {
                    return (tr("omlx.last", String(accepted), String(checked)), .neutral)
                }
                if omlxActive == true { return (tr("omlx.active"), .confirmed) }
                return (tr("omlx.wait"), .neutral)
            }
            if running_engine == "splash" { return (tr("mtp.runtime.splash"), .neutral) }
            if !runningMTP { return (tr("mtp.runtime.plain"), .neutral) }
            if state == "starting" { return (tr("mtp.runtime.loading"), .neutral) }
            if state == "busy" { return (tr("runtime.unavailable"), .neutral) }
            if let mtpFailure { return (tr("mtp.failure." + mtpFailure), .warning) }
            let exclusiveMTP = runningSpeculation == "draft-mtp"
            return counted(mtpAccepted, mtpGenerated) ?? (exclusiveMTP ? counted(draftAccepted, draftGenerated) : nil) ??
                (tr(samples?.contains { $0.source == "llama.cpp" } == true ? "mtp.runtime.no-stats" : "mtp.wait"), .neutral)
        }
        if state == "failed", runningMTP && running_model == model_path && engine == "mtp" {
            return (tr("mtp.failure." + (mtpFailure ?? "server")), .warning)
        }
        if engine == "omlx" {
            if state == "failed" { return (tr("omlx.failed"), .warning) }
            return (lightningLabel, .neutral)
        }
        if engine != "mtp" { return (tr("runtime.not-selected"), .neutral) }
        if llamaAvailable == false { return (tr("mtp.runtime.no-llama"), .warning) }
        if !canUseMTP { return (tr("mtp.runtime.model"), .warning) }
        return (tr("mtp.chosen"), .neutral)
    }

    var activeContext: String? {
        effectiveContext.map { tr("context.active", $0, $0.formatted(.number.locale(Language.locale))) }
    }

    var accelerationRuntime: (text: String, tone: StatusTone) {
        (active ? running_engine : engine) == "splash" ? dflashRuntime : mtpRuntime
    }

    var dflashRuntime: (text: String, tone: StatusTone) {
        if state == "loading" { return (tr("runtime.pending"), .neutral) }
        if state == "foreign" { return (tr("dflash.runtime.foreign"), .warning) }
        if active && running_engine == "omlx" { return (tr("runtime.not-selected"), .neutral) }
        if active && running_engine != "splash" { return (tr("dflash.runtime.llama"), .neutral) }
        if !active && engine != "splash" { return (tr("runtime.not-selected"), .neutral) }
        switch state {
        case "ready":
            guard let generated = dflashGenerated, let accepted = dflashAccepted else {
                return (tr("dflash.runtime.unknown"), .neutral)
            }
            return counted(accepted, generated) ?? (tr("dflash.runtime.wait"), .neutral)
        case "starting": return (tr("dflash.runtime.loading"), .neutral)
        case "busy": return (tr("runtime.unavailable"), .neutral)
        case "failed" where running_engine == "splash" && running_model == model_path:
            return (tr("dflash.runtime.failed"), .warning)
        default:
            return draft ? (tr("dflash.runtime.stopped"), .neutral) : (tr("draft.files.missing"), .warning)
        }
    }

    var imageSupport: (text: String, tone: StatusTone) {
        if active {
            if state == "starting" { return (tr("vision.loading"), .neutral) }
            if state == "busy" { return (tr("vision.busy"), .neutral) }
            if visionRestartNeeded == true { return (tr("vision.restart"), .neutral) }
            if let runningVision {
                return runningVision ? (tr("vision.active"), .confirmed) : (tr("vision.text-only"), .warning)
            }
            return (tr("vision.unknown"), .neutral)
        }
        if mlx { return (tr("vision.after-start"), .neutral) }
        if visionUnread == true { return (tr("vision.projector.unread"), .warning) }
        if isGGUF { return vision ? (tr("vision.projector.ready"), .neutral) : (tr("vision.projector.missing"), .warning) }
        return ("—", .neutral)
    }
    var projectProblem: String? {
        if state == "foreign" { return "foreign" }
        if model != "ok" { return "model" }
        if engine == "splash", splashModel == false { return "splash-model" }
        if engine == "splash", splashTokenizerMissing == true { return "tokenizer" }
        if engine == "omlx", omlxNeedsCode == true, omlxTrusted != true { return "omlx-code" }
        if claude != "ok" || engine_bin != "ok" { return "dependency" }
        if assist != "ok" { return engine == "mtp" ? "mtp" : "draft" }
        return nil
    }
}

struct LocalCLI: Sendable {
    let executable: URL
    let environment: [String: String]
    init(executable: URL? = nil, environment: [String:String]? = nil) {
        self.executable = executable ?? Bundle.main.resourceURL!.appendingPathComponent("Tools/bin/locopus")
        self.environment = environment ?? ProcessInfo.processInfo.environment.filter {
            !$0.key.hasPrefix("QWEN4_") && !["BASH_ENV","ENV","SHELLOPTS","LOCOPUS_INSTALL","LOCOPUS_LANGUAGE","LOCOPUS_SETUP_CONFIG"].contains($0.key)
        }
    }
    struct Failure: Error {
        let kind: String
        var detail: String? = nil
    }
    func run(_ args: [String], removal: Bool = false) async throws -> Data {
        let processEnvironment = environment.merging(["LOCOPUS_LANGUAGE": Language.code]) { explicit, _ in explicit }
        return try await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = removal ? URL(fileURLWithPath: "/bin/bash") : executable
            process.environment = processEnvironment
            process.arguments = removal ? [executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("lib/remove-native.sh").path] + args : args
            process.standardInput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.standardOutput = pipe
            try process.run()
            let output = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                if removal, let line = output.split(separator: 10).last,
                   let event = try? JSONDecoder().decode(InstallerEvent.self, from: Data(line)),
                   event.operation == .uninstall, event.state == .failed, let code = event.errorCode {
                    throw Failure(kind: code, detail: event.params["detail"])
                }
                if process.terminationStatus == 3 && args.first == "select-projector" { throw Failure(kind: "projector-model") }
                throw Failure(kind: args.first == "select-model" ? "model" : args.first ?? "status")
            }
            return output
        }.value
    }

    func text(_ args: [String]) async throws -> String {
        let bytes = try await run(args)
        return String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .newlines)
    }
    func snapshot() async throws -> Snapshot {
        let value = try JSONDecoder().decode(Snapshot.self, from: await run(["status","--json"]))
        guard value.version == 1 else { throw Failure(kind: "status") }
        return value
    }
}

enum Panel: String, CaseIterable {
    case status, model, permissions, context, updates
    var icon: String {
        switch self {
        case .status: return "waveform.path.ecg"
        case .model: return "cpu"
        case .permissions: return "checkmark.shield"
        case .context: return "cylinder"
        case .updates: return "terminal"
        }
    }
    var title: String { tr("panel." + rawValue) }
}

@MainActor
final class Desktop: ObservableObject {
    @Published var snapshot = Snapshot()
    @Published var projects = [String]()
    @Published var selected = ""
    @Published var panel: Panel?
    @Published var working = false
    @Published var feedback: String?
    @Published var logs = ""
    @Published var claudeVersion = ""
    @Published var picker: Editor?
    @Published var confirmation: Request?
    @Published var removal = false
    @Published var showServers = false
    @Published var engineSetup: EngineSetupRequest?
    struct EngineSetupRequest: Identifiable {
        let id = UUID()
        let engine: Engine
        let modelPath: String
    }
    @Published var session: SessionDraft?
    @Published var updating = false
    @Published var refreshedAt: Date?
    @Published var stale = false
    private var pending = false
    private var pendingProjects = false
    var revision = 0
    let cli: LocalCLI

    enum Editor: String, Identifiable {
        case port, context, memory
        var id: String { rawValue }
    }
    enum Request: String, Identifiable {
        case stop, restart, unrestricted, update, python
        var id: String { rawValue }
        var command: [String] {
            switch self {
            case .stop: return ["stop","--close-windows"]
            case .restart: return ["restart"]
            case .unrestricted: return ["permissions","bypassPermissions"]
            case .update: return ["update-claude"]
            case .python: return ["omlx-trust","on"]
            }
        }
    }

    init(cli: LocalCLI = LocalCLI()) { self.cli = cli }

    func refresh(projectList: Bool = false) async {
        guard !removal else { return }
        if working || updating {
            pending = true
            pendingProjects = pendingProjects || projectList
            return
        }
        updating = true
        defer { updating = false; resumePending() }
        let ticket = revision
        do {
            let result = try await cli.snapshot()
            guard ticket == revision else { return }
            snapshot = result
            refreshedAt = Date()
            stale = false
            if projectList {
                let list = try await cli.text(["recent"]).split(separator: "\n").map(String.init)
                guard ticket == revision else { return }
                projects = list
                if !list.contains(selected) { selected = list.first ?? "" }
            }
            if panel == .updates {
                let text = try await cli.text(["log","-n","80"])
                guard ticket == revision else { return }
                logs = Self.redact(text)
                if claudeVersion.isEmpty && result.claude == "ok" {
                    claudeVersion = await readClaudeVersion()
                }
            }
        } catch { if ticket == revision { stale = true } }
    }

    // Claude Code prints "2.1.355 (Claude Code)".
    private func readClaudeVersion() async -> String {
        ((try? await cli.text(["claude-version"])) ?? "").replacingOccurrences(of: " (Claude Code)", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func resumePending() {
        guard pending, !working, !updating else { return }
        let includeProjects = pendingProjects
        pending = false
        pendingProjects = false
        Task { await refresh(projectList: includeProjects) }
    }

    static func redact(_ text: String) -> String {
        text.replacingOccurrences(of: #"(?i)(bearer\s+|(?:token|authorization|api[_-]?key)\s*[=: ]+\s*(?:bearer\s+)?)[^\s,]+"#,
                                  with: "$1•••", options: .regularExpression)
            .replacingOccurrences(of: #"[0-9a-fA-F]{48}|sk-[A-Za-z0-9_-]{12,}"#, with: "•••", options: .regularExpression)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = tr("model.select")
        panel.message = tr("project.question")
        if panel.runModal() == .OK, let url = panel.url {
            guard !url.path.contains("\n") else { feedback = tr("problem.open"); return }
            selected = url.path
            projects.removeAll { $0 == selected }
            projects.insert(selected, at: 0)
        }
    }

    func chooseModel() { selectModel(mtp: false) }

    func chooseProjector() {
        guard snapshot.isGGUF else { return }
        let model = snapshot.model_path
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = false
        picker.message = tr("vision.projector.prompt")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        perform(["select-projector", url.path, model])
    }

    func selectModel(mtp: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseFiles = true
        picker.canChooseDirectories = true
        picker.message = tr(mtp ? "mtp.select" : "model.prompt")
        guard picker.runModal() == .OK, let url = picker.url else { return }
        if mtp && snapshot.llamaAvailable == false {
            guard !snapshot.active && snapshot.windows == 0 else { feedback = tr("servers.stop"); return }
            engineSetup = EngineSetupRequest(engine: .mtp, modelPath: url.path)
        } else {
            perform([mtp ? "select-mtp" : "select-model", url.path])
        }
    }

    func chooseEngine(_ engine: Engine) {
        guard engine != .splash || snapshot.splashFits else {
            feedback = tr(snapshot.splashSupported == false ? "error.SPLASH_HARDWARE" : "problem.splash-model")
            return
        }
        guard engine != .omlx || snapshot.mlx else { feedback = tr("problem.model"); return }
        if snapshot.needsSetup(engine) && (engine.supports(gguf: snapshot.isGGUF, mtp: snapshot.mtp)) {
            guard !snapshot.active && snapshot.windows == 0 else { feedback = tr("servers.stop"); return }
            guard snapshot.model == "ok" else { feedback = tr("problem.model"); return }
            engineSetup = EngineSetupRequest(engine: engine, modelPath: snapshot.model_path)
        } else if engine == .mtp && !snapshot.canUseMTP {
            selectModel(mtp: true)
        } else {
            perform(["engine", engine.rawValue])
        }
    }

    func showTerminal(folder: String) {
        Task {
            let ttys = (try? await cli.text(["terminal-ttys", folder])) ?? ""
            let targets = ttys.split(separator: "\n").map(String.init)
            guard !targets.isEmpty else { feedback = tr("terminal.missing"); return }
            guard let terminal = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Terminal").first,
                  let script = Bundle.main.url(forResource: "ShowTerminal", withExtension: "applescript") else {
                feedback = tr("terminal.missing")
                return
            }
            terminal.unhide()
            let outcome = await Task.detached {
                let process = Process(), pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = [script.path] + targets
                process.standardOutput = pipe
                process.standardError = pipe
                process.standardInput = FileHandle.nullDevice
                do { try process.run() } catch { return "failed" }
                let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                process.waitUntilExit()
                if process.terminationStatus == 0 { return result == "shown" ? "shown" : "missing" }
                return result.contains("(-1743)") ? "automation" : "failed"
            }.value
            guard outcome != "shown" else { return }
            terminal.activate(options: [.activateAllWindows])
            feedback = tr("terminal." + outcome)
        }
    }

    func openProject() { launchProject(restart: false) }

    // Setup installs a missing engine, Claude Code and DFlash2.
    private func setUpEngine() -> Bool {
        guard let engine = Engine(rawValue: snapshot.engine), snapshot.model == "ok", !snapshot.active, snapshot.windows == 0,
              engine.supports(gguf: snapshot.isGGUF, mtp: snapshot.mtp, splashSupported: snapshot.splashFits)
        else { return false }
        engineSetup = EngineSetupRequest(engine: engine, modelPath: snapshot.model_path)
        return true
    }

    func launchProject(restart: Bool) {
        if let reason = snapshot.projectProblem {
            if reason == "omlx-code" { confirmation = .python; return }
            if !["dependency","draft","tokenizer"].contains(reason) || !setUpEngine() { feedback = tr("problem." + reason) }
            return
        }
        if selected.isEmpty || !FileManager.default.fileExists(atPath: selected) {
            selected = ""
            chooseFolder()
        }
        guard !selected.isEmpty else { return }
        session = SessionDraft(folder: selected, context: snapshot.context, mode: snapshot.permission, restart: restart)
    }

    func submit(_ draft: SessionDraft) {
        guard session?.id == draft.id, draft.valid, !working else { return }
        let restart = draft.requiresRestart(snapshot)
        guard !restart || snapshot.windows == 0 else { return }
        session = nil
        perform(["open-session", draft.folder, draft.context, draft.mode, restart ? "restart" : "reuse"])
    }

    func confirm(_ request: Request) {
        guard request == .python else { perform(request.command); return }
        // The session window opens right after the permission is saved.
        perform(request.command + [snapshot.model_path]) { [weak self] in
            if self?.snapshot.omlxTrusted == true { self?.launchProject(restart: false) }
        }
    }

    func perform(_ arguments: [String], then: (() -> Void)? = nil) {
        guard !working else { return }
        if arguments == ["restart"] { launchProject(restart: true); return }
        working = true
        revision += 1
        Task {
            defer { working = false; resumePending() }
            do {
                let before = arguments.first == "update-claude" ? await readClaudeVersion() : ""
                _ = try await cli.run(arguments)
                if arguments.first == "stop-if-idle" {
                    NSApp.terminate(nil)
                    return
                }
                snapshot = try await cli.snapshot()
                refreshedAt = Date()
                stale = false
                if arguments.first == "open-session" { panel = .status }
                if arguments.first == "update-claude" {
                    claudeVersion = await readClaudeVersion()
                    feedback = before == claudeVersion ? tr("update.complete", claudeVersion)
                        : tr("update.changed", before, claudeVersion)
                } else if ["select-model","select-mtp"].contains(arguments.first ?? ""),
                          let engine = Engine(rawValue: snapshot.engine), snapshot.missing(engine), setUpEngine() {
                    // The chosen model needs an engine that is not installed: the setup sheet is open now.
                } else if ["engine","omlx-mtp","omlx-concurrent","omlx-trust","memory","context","model","select-mtp","select-model","select-projector"].contains(arguments.first ?? "") && snapshot.active {
                    if then == nil { feedback = tr("restart.info") }
                }
                then?()
            } catch {
                feedback = tr("problem." + ((error as? LocalCLI.Failure)?.kind ?? "status"))
            }
        }
    }

    func copy(_ value: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(value, forType: .string)
    }
}

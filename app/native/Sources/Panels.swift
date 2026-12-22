import SwiftUI
import AppKit

struct Tile<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    var compact = false
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 5 : 8, content: content)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, compact ? 9 : 13)
            .background(Color.surface(0xffffff, 0x26292e, scheme), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(.primary.opacity(0.09)))
    }
}

extension Launcher {
    func metric(_ title: String, _ value: String, _ note: String) -> some View {
        Tile(compact: true) {
            VStack(alignment: .leading, spacing: 5) {
                Text(tr(title)).foregroundStyle(.secondary)
                Text(value).font(.headline).lineLimit(1).minimumScaleFactor(0.85).truncationMode(.middle).help(value)
                Text(note).font(.caption).lineLimit(2).foregroundStyle(.secondary).help(note)
            }
        }
    }

    func memorySize(_ value: Double) -> String {
        tr("memory.size", value.formatted(.number.locale(Language.locale).precision(.fractionLength(1))))
    }

    var memoryValue: String {
        guard info.rssKB > 0 else { return "—" }
        let number = (Double(info.rssKB) / 1048576).formatted(.number.locale(Language.locale).precision(.fractionLength(1)))
        return tr("memory.size", number)
    }

    @ViewBuilder var overview: some View {
        Tile(compact: true) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    indicator(true)
                    Text(info.state == "ready" ? info.activeContext ?? tr("state.note.ready") : tr("state.note." + info.state))
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                if info.active || info.windows > 0 {
                    Button(tr("project.terminal"), action: desktop.openProject)
                        .disabled(info.projectProblem != nil)
                    Button(tr("action.stop")) { desktop.confirmation = .stop }.foregroundStyle(.red)
                    Button(tr("action.restart")) { desktop.confirmation = .restart }
                        .disabled(info.windows > 0).help(tr("restart.help"))
                } else {
                    Button(tr("action.start")) { desktop.openProject() }
                        .disabled(info.projectProblem != nil)
                }
            }.frame(minHeight: 40)
        }
        HStack(spacing: 10) {
            let loaded = info.displayedModelPath
            metric("model.title", modelDisplayName(loaded),
                   info.needsRestart ? tr("model.pending") : info.mlx ? "MLX" : info.isGGUF ? "GGUF" : "—").help(loaded)
            let engine = info.active ? info.running_engine : info.engine
            let depth = desktop.stale ? nil : info.runningLightningLabel
            metric("engine.title", tr("name." + engine) + (depth.map { " · " + $0 } ?? ""), acceleration.text)
            metric("port.memory", tr("port.value", String(info.port)) + " · " + memoryValue, tr("memory.rss") + (info.serverPID.map { " · PID \($0)" } ?? ""))
        }
        if info.active && info.running_engine == "omlx" && !desktop.stale {
            HStack {
                if let placement = info.omlxMemory?.placement {
                    Label(placement, systemImage: info.omlxMemory?.mode == "resident" ? "memorychip" : "externaldrive")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let jobs = info.runningJobs {
                    Text(tr("omlx.jobs.current", String(jobs))).foregroundStyle(.secondary)
                }
                Button(tr("omlx.details")) { desktop.panel = .context }.buttonStyle(.link)
            }.font(.callout).padding(.horizontal, 6)
        }
        if let sample = info.samples?.first {
            PerformanceTile(samples: info.samples ?? [], latest: sample, copy: desktop.copy, rowLimit: $requestRows)
        } else {
            Tile(compact: true) {
                HStack {
                    Label(tr("speed"), systemImage: "speedometer")
                    Spacer()
                    Text(tr("rate.missing")).foregroundStyle(.secondary)
                }
            }
        }
        TelemetryTile(modelPath: info.displayedModelPath)
        Tile(compact: true) {
            HStack {
                Label(tr("windows", info.windows), systemImage: "macwindow").font(.headline)
                Spacer()
                if info.windows > 0 {
                    Button(tr("terminal.show")) {
                        desktop.showTerminal(folder: info.folders.contains(desktop.selected) ? desktop.selected : "")
                    }
                }
            }
            if info.windows == 0 {
                let minutes = info.autostopMinutes.flatMap(Int.init) ?? 0
                Text(tr(!info.active ? "windows.none" : minutes > 0 ? "windows.idle" : "windows.keep-warm", minutes))
                    .foregroundStyle(.secondary).font(.callout)
            }
            ForEach(info.sessionWindows) { session in
                HStack {
                    Label(abbreviated(session.folder), systemImage: "folder").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if session.launchPermission != nil {
                        Text(session.permissionLabel).font(.caption).foregroundStyle(.secondary)
                            .help(tr("mode.window.title"))
                    }
                    Button(tr("reveal")) { NSWorkspace.shared.open(URL(fileURLWithPath: session.folder, isDirectory: true)) }
                }
            }
        }
        if let why = info.projectProblem { Text(tr("problem." + why)).foregroundStyle(.orange) }
    }

    func option(_ key: String, selected: Bool, warning: Bool = false, note: String? = nil, hint: String? = nil,
                action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.indigoAccent : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(tr(key))
                        if let note { Text(note).font(.caption).foregroundStyle(.orange) }
                        if let hint { Text(hint).font(.caption).foregroundStyle(.secondary) }
                        if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                    }
                    Text(tr(key + ".info")).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
            }.contentShape(Rectangle())
                .background(warning ? Color.orange.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    func badge(_ label: String, _ yes: Bool, _ used: Bool = true, value: String? = nil) -> some View {
        badge(label, value: value ?? tr(!yes ? "unavailable" : used ? "available" : "unused"),
              tone: !yes && used ? .warning : yes && used ? .confirmed : .neutral)
    }

    func badge(_ label: String, value: String, tone: StatusTone) -> some View {
        let color: Color = tone == .confirmed ? .green : tone == .warning ? .orange : .secondary
        return HStack {
            Text(label).lineLimit(1).truncationMode(.middle).help(label)
            Spacer()
            Text(value)
                .multilineTextAlignment(.trailing)
                .font(.callout).foregroundStyle(color)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
        }
    }

    @ViewBuilder var modelPanel: some View {
        Tile(compact: true) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("model.current")).foregroundStyle(.secondary)
                    Text(info.modelName).font(.title3.bold()).lineLimit(1).truncationMode(.middle)
                    Text(abbreviated(info.model_path)).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).help(info.model_path)
                }
                Spacer()
                if info.isGGUF {
                    Button(tr("vision.projector.select"), action: desktop.chooseProjector)
                        .help(tr("vision.projector.help"))
                        .disabled(desktop.working || desktop.stale)
                }
                Button(tr("model.replace"), action: desktop.chooseModel)
            }
        }
        Tile(compact: true) {
            Text(tr("engine.title")).font(.headline)
            ForEach(Engine.allCases, id: \.self) { engine in
                option("engine." + engine.rawValue, selected: info.engine == engine.rawValue,
                       note: info.missing(engine) ? tr("servers.missing") : nil,
                       hint: info.neededFormat(engine).map { tr("engine.needs." + $0) }) {
                    desktop.chooseEngine(engine)
                }.disabled(engine == .omlx ? !info.mlx :
                           engine != .mtp && !engine.supports(gguf: info.isGGUF, mtp: info.mtp,
                                                              splashSupported: info.splashFits))
            }
            if let activeEngine = Engine(rawValue: info.engine), activeEngine != .splash || info.splashFits,
               info.needsSetup(activeEngine) {
                Button(tr(info.missing(activeEngine) ? "engine.install" : "engine.prepare", activeEngine.packageName)) { desktop.chooseEngine(activeEngine) }
                    .disabled(info.model != "ok")
            }
            if let status = engineSelectionStatus {
                Divider()
                Text(status).font(.callout).foregroundStyle(.secondary)
            }
        }
        Tile(compact: true) {
            Text(tr("runtime.acceleration")).font(.headline)
            let dflash = runtimeStatus(info.dflashRuntime)
            let mtp = runtimeStatus(info.mtpRuntime)
            if info.engine == "omlx" {
                OMLXOptions(hasMTP: info.mtpKind == "mlx", dflash: info.omlxDFlash, mode: Binding(
                    get: { info.lightningMode }, set: { desktop.perform(["omlx-mtp", $0]) }),
                    trusted: Binding(get: { info.omlxTrusted == true }, set: {
                        desktop.perform(["omlx-trust", $0 ? "on" : "off", info.model_path])
                    })).disabled(desktop.stale || desktop.working)
                if info.mtpKind == "mlx" {
                    Text(tr("omlx.depth.help")).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if info.active && info.running_engine == "omlx" {
                    let current = info.runningLightningLabel.map { " · " + $0 } ?? ""
                    badge(tr("omlx.runtime") + current, value: mtp.text, tone: mtp.tone)
                }
            } else {
                badge("DFlash2", value: dflash.text, tone: dflash.tone)
                badge(info.running_engine == "omlx" && info.active ? "Lightning MTP" : "MTP", value: mtp.text, tone: mtp.tone)
            }
            if info.engine != "omlx" && !desktop.stale && info.mtpKind == "mlx" {
                Text(tr("engine.mlx.head"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !desktop.stale && info.canUseMTP {
                Text(tr("mtp.model.head", info.mtpSource))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider().padding(.vertical, 3)
            let images = desktop.stale ? (text: tr("runtime.stale"), tone: StatusTone.neutral) : info.imageSupport
            badge(tr(info.active ? "vision.runtime.label" : "component.vision"), value: images.text, tone: images.tone)
        }
    }

    private var engineSelectionStatus: String? {
        if desktop.stale { return tr("runtime.stale") }
        if info.active {
            let engine = tr("name." + info.running_engine)
            if info.needsRestart { return tr("engine.pending", engine) }
            if info.state == "ready" { return tr("engine.live", engine) }
        }
        if info.engine == "splash", info.splashTokenizerMissing == true { return tr("problem.tokenizer") }
        if info.splashSupported == false { return tr("engine.splash.hardware") }
        return info.splashModel == false ? tr("problem.splash-model") : nil
    }

    private var acceleration: (text: String, tone: StatusTone) {
        runtimeStatus(info.accelerationRuntime)
    }

    private func runtimeStatus(_ status: (text: String, tone: StatusTone)) -> (text: String, tone: StatusTone) {
        desktop.stale ? (tr("runtime.stale"), .neutral) : status
    }

    @ViewBuilder var permissionsPanel: some View {
        permissionsSummary
        Tile {
            Text(tr("mode.title")).font(.headline)
            ForEach(SessionDraft.modes, id: \.self) { mode in
                option("mode." + mode, selected: info.permission == mode, warning: mode == "bypassPermissions") {
                    if mode == "bypassPermissions" { desktop.confirmation = .unrestricted }
                    else { desktop.perform(["permissions", mode]) }
                }
            }
        }
        Tile {
            HStack {
                Text(tr("access")).font(.headline)
                Spacer()
                Button(tr("access.open")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
                }
            }
            ForEach(Array([desktop.selected,info.model_path].filter { !$0.isEmpty }.enumerated()), id: \.offset) { _, path in
                badge(abbreviated(path), FileManager.default.isReadableFile(atPath: path))
            }
            Text(tr("access.info")).foregroundStyle(.secondary).font(.caption)
        }
    }

    private var permissionsSummary: some View {
        Tile {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("mode.window.title")).font(.headline)
                    if info.sessionWindows.isEmpty {
                        Text(tr(info.state == "loading" ? "runtime.pending" : "windows.none"))
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(info.sessionWindows) { session in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(session.permissionLabel).font(.title3.bold())
                                Text(abbreviated(session.folder)).font(.callout).foregroundStyle(.secondary)
                                    .lineLimit(1).truncationMode(.middle).help(session.folder)
                            }.accessibilityElement(children: .combine)
                        }
                        Text(tr("mode.window.info")).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("mode.saved.title")).font(.headline)
                    if info.state == "loading" {
                        Text(tr("runtime.pending")).foregroundStyle(.secondary)
                    } else {
                        Text(tr("mode." + info.permission)).font(.title3.bold())
                        Text(tr("mode.saved.info")).font(.caption).foregroundStyle(.secondary)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .contain)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder var contextPanel: some View {
        Tile {
            HStack {
                Text(tr("session.context")).font(.headline)
                Spacer()
                ForEach(["compact","clear"], id: \.self) { command in
                    Button(tr("session." + command)) {
                        desktop.copy("/" + command)
                        desktop.feedback = tr("session.copied", "/" + command)
                    }.help(tr("session.copy"))
                }
            }
            HStack {
                Text(tr("context.size", info.context)).font(.title3.bold())
                Spacer()
                Button(tr("change")) { desktop.picker = .context }
            }
            if let active = info.activeContext, let effective = info.effectiveContext {
                let requested = ContextSize.tokens(info.runningContext ?? info.context) ?? effective
                let client = min(effective, requested)
                Text(active).font(.callout)
                Text(tr("context.client", client, client.formatted(.number.locale(Language.locale))))
                    .foregroundStyle(.secondary).font(.callout)
            } else if info.active {
                Text(tr("context.wait")).foregroundStyle(.secondary).font(.callout)
            }
            Text(tr("context.info")).foregroundStyle(.secondary).font(.callout)
        }
        Tile {
            HStack {
                Text(tr("memory.title")).font(.headline)
                Spacer()
                Text(info.limit == "auto" ? tr("automatic") : tr("memory.size", info.limit))
                Button(tr("change")) { desktop.picker = .memory }
            }
            Text(tr(info.engine == "omlx" ? "omlx.guard" : "memory.help")).foregroundStyle(.secondary)
            Text(tr("restart.info")).font(.callout).foregroundStyle(.secondary)
        }
        Tile {
            Toggle(isOn: Binding(get: { info.highPriority == true }, set: {
                desktop.perform(["priority", $0 ? "high" : "normal"])
            })) {
                Text(tr("priority.title")).font(.headline)
            }.toggleStyle(.switch).disabled(desktop.stale || desktop.working)
            Text(tr("priority.help")).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        if info.engine == "omlx" {
            Tile {
                HStack {
                    Text(tr("omlx.jobs")).font(.headline)
                    Spacer()
                    Picker(tr("omlx.jobs"), selection: Binding(get: { info.omlxConcurrent ?? 1 }, set: {
                        desktop.perform(["omlx-concurrent", String($0)])
                    })) {
                        ForEach(1...8, id: \.self) { Text(String($0)).tag($0) }
                    }.labelsHidden().pickerStyle(.segmented).fixedSize()
                        .disabled(desktop.stale || desktop.working)
                }
                Text(tr("omlx.jobs.help")).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let jobs = info.runningJobs, info.active && !desktop.stale {
                    Text(tr("omlx.jobs.current", String(jobs))).font(.callout)
                }
            }
        }
        if info.active && info.running_engine == "omlx" && !desktop.stale, let memory = info.omlxMemory {
            Tile {
                Text(tr("omlx.memory")).font(.headline)
                if let placement = memory.placement {
                    Label(placement, systemImage: memory.mode == "resident" ? "memorychip" : "externaldrive")
                }
                if let required = memory.residentGB, let ceiling = memory.ceilingGB, let mapped = memory.mappedGB {
                    Text(tr("omlx.memory.help", memorySize(required), memorySize(ceiling), memorySize(mapped)))
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                }
                if let metal = memory.metalCapGB {
                    Text(tr("omlx.metal", memorySize(metal))).font(.callout).foregroundStyle(.secondary)
                }
                if let loaded = memory.loadedGB {
                    Text(tr("omlx.loaded", memorySize(loaded))).font(.callout).foregroundStyle(.secondary)
                }
            }
        }
        Tile {
            Text(tr("memory.current")).font(.headline)
            Text(tr("memory.total", memoryValue, String(ProcessInfo.processInfo.physicalMemory >> 30)))
            Text(tr("memory.note")).foregroundStyle(.secondary).font(.callout)
        }
    }

    @ViewBuilder var updatesPanel: some View {
        Tile {
            HStack {
                Text(tr("updates")).font(.headline)
                Spacer()
                Button(tr("upgrade.button")) { showUpdate = true; updater.check() }
                    .buttonStyle(.borderedProminent).tint(.indigoAccent)
                Button(tr("action.update")) { desktop.confirmation = .update }
                    .disabled(info.claude != "ok")
            }
            Text(tr("versions", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—",
                    desktop.claudeVersion.isEmpty ? "—" : desktop.claudeVersion))
            Text(tr("update.info")).font(.callout).foregroundStyle(.secondary)
        }
        Tile {
            HStack {
                Text(tr("port.value", String(info.port))).font(.headline)
                Spacer()
                Button(tr("change")) { desktop.picker = .port }.disabled(info.active)
            }
            Text(tr(info.active ? "port.stop" : "port.help")).foregroundStyle(.secondary).font(.callout)
        }
        Tile {
            HStack {
                Text(tr("logs")).font(.headline)
                Spacer()
                Button(tr("logs.copy")) { desktop.copy(desktop.logs) }.disabled(desktop.logs.isEmpty)
            }
            AdaptiveScroll {
                Text(desktop.logs.isEmpty ? tr("logs.empty") : desktop.logs).font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }.frame(height: 76).background(.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
        }
        HStack {
            Button(tr("restore")) { desktop.restore() }
            Spacer()
            Button(tr("servers.manage")) { desktop.showServers = true }
        }
    }
}

struct SettingEditor: View {
    @ObservedObject var desktop: Desktop
    let field: Desktop.Editor
    @State private var value = ""
    @State private var amount = 20.0
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(field == .memory ? tr("editor.memory", String(MemoryLimit.range.upperBound)) : tr("editor." + field.rawValue))
                .font(.title3.bold())
            if field == .memory {
                Slider(value: $amount, in: Double(MemoryLimit.range.lowerBound)...Double(MemoryLimit.range.upperBound), step: 1)
                    .tint(.indigoAccent)
                Text(tr("memory.size", String(Int(amount))))
            } else if field == .context {
                HStack {
                    TextField("120K", text: $value)
                    Menu(tr("session.sizes")) {
                        ForEach(ContextSize.presets, id: \.self) { size in Button(size) { value = size } }
                    }.fixedSize()
                }
                if ContextSize.tokens(value) == nil {
                    Text(tr("problem.context")).font(.callout).foregroundStyle(.orange)
                }
            } else { TextField("", text: $value) }
            HStack {
                Button(tr("cancel")) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if field != .context {
                    Button(tr("automatic")) { desktop.perform([field.rawValue,"auto"]); dismiss() }
                }
                Button(tr("apply")) {
                    desktop.perform([field.rawValue, field == .memory ? String(Int(amount)) : value])
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(field == .context ? ContextSize.tokens(value) == nil : field == .port && value.isEmpty)
            }
        }.frame(width: 390).padding(24).onAppear {
            value = field == .context ? desktop.snapshot.context : String(desktop.snapshot.port)
            amount = Double(desktop.snapshot.limit) ?? 20
        }
    }
}

struct PerformanceTile: View {
    let samples: [PerformanceSample]
    let latest: PerformanceSample
    let copy: (String) -> Void
    @Binding var rowLimit: Int
    private static let rowLimits = 1...5
    private var displayLimit: Int {
        min(max(rowLimit, Self.rowLimits.lowerBound), Self.rowLimits.upperBound)
    }
    var visibleSamples: ArraySlice<PerformanceSample> { samples.prefix(displayLimit) }
    private var isOMLX: Bool { latest.source == "oMLX" }
    private var labels: [String] {
        let keys = isOMLX ? ["finished","elapsed","wait","tokens","generation","average"] :
            ["time","input","cache","output","prefill","decode","ttft"]
        return keys.map { tr("sample." + $0) }
    }
    var copiedTable: String {
        ([latest.source, labels.joined(separator: "\t")] +
            samples.map { values($0).joined(separator: "\t") }).joined(separator: "\n")
    }
    func values(_ sample: PerformanceSample) -> [String] {
        func count(_ value: Int?) -> String { value.map(String.init) ?? "—" }
        func rate(_ value: Double?) -> String {
            value?.formatted(.number.locale(Language.locale).precision(.fractionLength(1))) ?? "—"
        }
        if isOMLX {
            let seconds = sample.elapsedSeconds?.formatted(.number.locale(Language.locale).precision(.fractionLength(2)))
            return [sample.clock ?? "—", seconds ?? "—", rate(sample.estimatedWait), count(sample.output), rate(sample.decode), rate(sample.averageRate)]
        }
        return [sample.clock ?? "—", count(sample.input), count(sample.cached), count(sample.output),
                rate(sample.prefill), rate(sample.decode), rate(sample.ttft)]
    }
    var body: some View {
        Tile(compact: true) {
            HStack {
                Text(tr("sample.title")).font(.headline)
                Text(latest.source).foregroundStyle(.secondary)
                Spacer()
                HStack(spacing: 6) {
                    Text(tr("sample.rows.label")).font(.callout).foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Picker(tr("sample.rows.label"), selection: Binding(get: { displayLimit }, set: { rowLimit = $0 })) {
                        ForEach(Self.rowLimits, id: \.self) { count in
                            Text(String(count)).tag(count)
                        }
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }.fixedSize()
                Button(tr("sample.copy")) {
                    copy(copiedTable)
                }.help(tr("sample.copy.help"))
            }
            Grid(alignment: .trailing, horizontalSpacing: 8, verticalSpacing: 5) {
                GridRow {
                    ForEach(labels, id: \.self) { title in
                        Text(title).font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                ForEach(Array(visibleSamples.enumerated()), id: \.offset) { index, row in
                    GridRow {
                        ForEach(Array(values(row).enumerated()), id: \.offset) { i, value in
                            Text(value).font(.callout.monospacedDigit())
                                .fontWeight(isOMLX && index == 0 ? .semibold : .regular)
                                .foregroundStyle(i == 5 ? Color.accentColor : Color.primary)
                        }
                    }
                }
            }.lineLimit(1).minimumScaleFactor(0.8)
            if isOMLX {
                Text(tr("sample.omlx.note")).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(tr("sample.omlx.help"))
            }
            if let cycles = latest.cycleTokens {
                let tokens = cycles.formatted(.number.locale(Language.locale).precision(.fractionLength(1)))
                Text(tr("draft.cycle", tokens)).font(.caption).foregroundStyle(.secondary)
                    .help(tr("draft.cycle.help"))
            }
        }
    }
}

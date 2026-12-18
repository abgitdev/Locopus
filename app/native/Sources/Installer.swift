import SwiftUI
import AppKit

#if !RENDER_TEST && !LAUNCHER
@main
struct LocopusApp: App {
    @AppStorage(Language.preference) private var language = "system"
    @StateObject private var setup = SetupSession()
    var body: some Scene {
        let _ = language
        Window(Text(tr("app.title", tr("app.name"))), id: "setup") {
            if setup.checkingMac {
                MacCheckProgress(setup: setup)
            } else if let mac = setup.mac {
                Installer(mac: mac, setup: setup)
                        .id(language)
                    .onDisappear { setup.stop() }
                    .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in setup.stop() }
            } else {
                VStack(spacing: 16) {
                    Label(tr("error.SCRIPT"), systemImage: "exclamationmark.triangle")
                    Button(tr("close")) { NSApp.terminate(nil) }
                }.padding(32)
            }
        }
        .windowResizability(.contentSize)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

#endif

extension Color {
    static let indigoAccent = Color(red: 0.40, green: 0.392, blue: 0.94)
    static func surface(_ light: Int, _ dark: Int, _ scheme: ColorScheme) -> Color {
        let rgb = scheme == .dark ? dark : light
        return Color(red: Double(rgb >> 16) / 255, green: Double(rgb >> 8 & 255) / 255,
                     blue: Double(rgb & 255) / 255)
    }
}

struct Card<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    let title: String
    var warning = false
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                if warning { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red) }
                Text(title).font(.headline)
                Spacer()
            }.padding(.horizontal, 16).frame(height: 34).background(.primary.opacity(0.025))
            Divider()
            content().padding(.horizontal, 16)
        }
        .background(warning ? Color.surface(0xfbe6e5, 0x462c2f, scheme) : .surface(0xffffff, 0x26292e, scheme))
        .clipShape(RoundedRectangle(cornerRadius: 11))
        .overlay(RoundedRectangle(cornerRadius: 11).stroke(warning ? .red.opacity(0.45) : .primary.opacity(0.11)))
    }
}

struct OMLXOptions: View {
    let hasMTP: Bool
    @Binding var mode: String
    @Binding var trusted: Bool

    var body: some View {
        HStack {
            Text("Lightning MTP").fontWeight(.medium).fixedSize()
            Spacer()
            if hasMTP {
                Picker(tr("omlx.depth"), selection: $mode) {
                    ForEach(LightningDepth.modes, id: \.self) { value in
                        Text(LightningDepth.label(value)).tag(value)
                    }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 368)
                    .help(tr("omlx.depth.help"))
            } else { Text(tr("omlx.no-head")).foregroundStyle(.secondary).font(.callout) }
        }
        Toggle(tr("omlx.trust"), isOn: $trusted).toggleStyle(.checkbox)
            .font(.callout).help(tr("omlx.trust.help"))
    }
}

struct Installer: View {
    let mac: MacInfo
    @Environment(\.colorScheme) private var scheme
    @ObservedObject var setup: SetupSession
    var finishEngineSetup: (() -> Void)? = nil
    @State private var showConfirmation = false
    @State private var details = false
    @State private var backup: URL?
    @State private var restoring = false
    @State private var result: String?
    @State private var confirmRestore = false

    private var header: some View {
        HStack(spacing: 10) {
            AppIcon()
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("app.name")).font(.title3.bold())
                Text(tr("app.caption")).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            let current = setup.page.rawValue
            ForEach(Array(["check", "choose", "install", "done"].enumerated()), id: \.offset) { n, key in
                if n != 0 { Circle().fill(.tertiary).frame(width: 3, height: 3) }
                HStack(spacing: 6) {
                    if n < current {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text(String(n + 1)).font(.caption.bold())
                            .foregroundStyle(n == current ? Color.indigoAccent : Color.secondary)
                            .frame(width: 18, height: 18)
                            .background(n == current ? Color.white : .secondary.opacity(0.16), in: Circle())
                    }
                    Text(tr(key)).foregroundStyle(n == current ? Color.white : n < current ? .primary : .secondary)
                }
                .padding(.vertical, 6).padding(.horizontal, 8)
                .background(n == current ? Color.indigoAccent : .clear, in: RoundedRectangle(cornerRadius: 7))
            }
        }.padding(.horizontal, 20).frame(height: 64)
    }

    private var checks: some View {
        let titles = [tr("cpu"), tr("chip", mac.chip.isEmpty ? tr("chip.unknown") : mac.chip),
                      tr("system", mac.version), tr("ram", String(mac.gigabytes))]
        return VStack(spacing: 12) {
            Card(title: tr("check.title")) {
                VStack(spacing: 0) {
                    ForEach(0..<4) { i in
                        let pass = mac.checks[i]
                        let key = ["cpu", "chip", "system", "ram"][i]
                        let unknownChip = i == 1 && !pass && mac.checks[0]
                        let color = unknownChip ? Color.secondary : pass ? Color.surface(0x22813e, 0x4bc76b, scheme) : .red
                        if i != 0 { Divider() }
                        HStack {
                            Image(systemName: unknownChip ? "info.circle" : pass ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(color).font(.title3)
                            Text(titles[i])
                            Spacer()
                            Text(tr(unknownChip ? "chip.unknown" : key + (pass ? ".ok" : ".error"))).foregroundStyle(color)
                        }.frame(minHeight: 36)
                    }
                }
            }
            if !mac.supported {
                Label(tr("check.block"), systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(.top, 8)
    }

    private func pickModel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = tr("model.prompt")
        panel.prompt = tr("model.select")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        setup.search(url)
    }

    private var model: some View {
        VStack(spacing: 12) {
            Card(title: tr(setup.searching ? "searching" : setup.issue != nil ? "model.error" : "model.found"),
                 warning: setup.issue != nil) {
                VStack(alignment: .leading, spacing: 8) {
                    if let choice = setup.choice {
                        HStack {
                            if setup.models.count > 1 {
                                Menu(choice.name) {
                                    ForEach(setup.models) { item in
                                        let hasSameName = setup.models.contains { $0.path != item.path && $0.name == item.name }
                                        let name = hasSameName ? abbreviated(item.path) : item.name
                                        Button(tr("model.option", name, item.format.uppercased(), item.size)) { setup.select(item, keepingEngine: true) }
                                    }
                                }.lineLimit(1)
                            } else {
                                Text(choice.name).font(.headline).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer()
                            Text(tr("model.size", choice.format.uppercased(), choice.size))
                                .font(.callout).foregroundStyle(.secondary)
                            Button(tr("model.change"), action: pickModel)
                        }
                        Text(choice.path).lineLimit(1).truncationMode(.middle).help(choice.path)
                            .foregroundStyle(.secondary)
                        if let issue = setup.issue {
                            Label(tr("error." + issue), systemImage: "exclamationmark.triangle.fill")
                                .font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                        if setup.availableEngines(for: choice).isEmpty {
                            Label(tr("error.SPLASH_HARDWARE"), systemImage: "info.circle")
                                .foregroundStyle(.secondary).font(.callout).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Label(tr(setup.recommendsChoice ? "model.starter" : "model.valid"), systemImage: "checkmark.circle.fill")
                                .foregroundStyle(.green).font(.callout)
                        }
                    } else {
                        if setup.searching {
                            HStack {
                                ActivityRing()
                                Text(tr("search.info"))
                            }
                        } else {
                            let missingGGUF = setup.issue == "EMPTY" && !mac.splashSupported
                            Text(tr(missingGGUF ? "error.EMPTY.gguf" : "error." + (setup.issue ?? "EMPTY")))
                                .fixedSize(horizontal: false, vertical: true)
                            if setup.issue == "EMPTY",
                               let download = URL(string: missingGGUF ? "https://huggingface.co/unsloth/Qwen4-35B-A3B-GGUF" :
                                "https://huggingface.co/mlx-community/Qwen4-35B-A3B-4bit/tree/main") {
                                Link(tr(missingGGUF ? "model.download.gguf" : "model.download"), destination: download)
                                Text(tr(missingGGUF ? "model.download.gguf.info" : "model.download.info"))
                                    .font(.callout).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        HStack {
                            Spacer()
                            Button(tr("model.choose"), action: pickModel)
                                .buttonStyle(.borderedProminent).tint(.indigoAccent)
                            if !setup.searching { Button(tr("search.again")) { setup.search() } }
                        }
                    }
                }.frame(minHeight: 76).padding(.vertical, 8)
            }
            if let choice = setup.choice, !setup.availableEngines(for: choice).isEmpty {
                let gguf = choice.format == "gguf"
                let engines = setup.availableEngines(for: choice)
                Card(title: tr("engine.title")) {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            if setup.engine == setup.recommendedEngine {
                                Label(setup.engine.packageName, systemImage: "checkmark.circle.fill")
                                    .font(.headline).foregroundStyle(.primary)
                                Text(tr("engine.recommended")).font(.callout).foregroundStyle(.secondary)
                            } else {
                                Text(setup.engine.title).font(.headline)
                            }
                            Spacer()
                            if engines.count > 1 {
                                Menu(tr("engine.options")) {
                                    ForEach(engines, id: \.self) { engine in
                                        Button {
                                            setup.engine = engine
                                        } label: {
                                            if engine == setup.engine { Label(engine.title, systemImage: "checkmark") }
                                            else { Text(engine.title) }
                                        }
                                    }
                                }.fixedSize()
                            }
                        }
                        if setup.engine == .omlx {
                            OMLXOptions(hasMTP: choice.mtpKind == "mlx", mode: $setup.omlxMTP, trusted: $setup.omlxTrusted)
                        } else {
                            Text(setup.engine.explanation(gguf: gguf)).font(.callout)
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if gguf && (choice.mtp || setup.engine != .llama) {
                            Text(tr(choice.mtp ? "engine.gguf.mtp" : "engine.gguf.standard"))
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        if !mac.splashSupported && setup.engine != .omlx {
                            Text(tr("engine.splash.hardware")).font(.caption)
                                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.vertical, 10)
                }
            }
        }
    }

    private var installation: some View {
        VStack(spacing: 12) {
            let current = setup.progress.last
            let enginePhase = setup.engine.phase
            let rows: [(name: String, phases: [String])] = [
                ("brew", ["mac","brew"]), (enginePhase, [enginePhase]),
                ("claude", ["claude"]), ("model", ["model","location"]),
            ] + (setup.engine == .splash ? [("draft", ["draft"])] : []) +
                [("icons", ["icons","dock","launch"])]
            Card(title: tr("progress.title", current?.step ?? 1, current?.total ?? 12)) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        let event = row.phases.compactMap { setup.progress.phases[$0] }.last
                        let state = event?.state
                        let name = row.name
                        let skipped = setup.progress.phases[name]?.state == .skipped
                        if index != 0 { Divider() }
                        HStack {
                            if state == .failed {
                                Image(systemName: "xmark.circle.fill").foregroundStyle(.red)
                            } else if state == .started && setup.issue == nil {
                                ActivityRing()
                            } else if state == .completed || state == .skipped || state == .finished {
                                Image(systemName: skipped ? "minus.circle" : "checkmark.circle.fill")
                                    .foregroundStyle(skipped ? Color.secondary : .green)
                            } else {
                                Image(systemName: "circle").foregroundStyle(.secondary)
                            }
                            Text(tr("row." + name))
                            Spacer()
                            Text(rowStatus(event, skipped)).font(.callout).foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                        }.frame(height: 29)
                    }
                }
            }
            if let code = setup.issue {
                Label(tr("error." + code), systemImage: "exclamationmark.triangle.fill")
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                let fraction = Double(max(0, (current?.step ?? 1) - 1)) / Double(current?.total ?? 12)
                GeometryReader { box in
                    Capsule().fill(.secondary.opacity(0.22)).overlay(alignment: .leading) {
                        Capsule().fill(Color.indigoAccent).frame(width: box.size.width * fraction)
                    }
                }.frame(height: 5).accessibilityLabel(tr("progress"))
                    .accessibilityValue(fraction.formatted(.percent))
            }
        }
    }

    private func rowStatus(_ event: InstallerEvent?, _ skipped: Bool) -> String {
        guard let event else { return tr("waiting") }
        if event.state == .failed { return tr("failed") }
        if event.state == .started { return tr(event.key) }
        if skipped { return tr("skipped") }
        if let version = event.params["version"], !version.isEmpty { return version }
        return tr("done")
    }

    private var summary: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 48)).foregroundStyle(.green)
            Text(tr("success")).font(.title.bold())
            Card(title: tr("summary")) {
                VStack(spacing: 0) {
                    let enginePhase = setup.engine.phase
                    ForEach([enginePhase, "claude", "model"], id: \.self) { key in
                        if key != enginePhase { Divider() }
                        HStack {
                            Text(tr("row." + key))
                            Spacer()
                            if let disposition = setup.progress.phases[key]?.params["disposition"] {
                                Text(tr("setup." + disposition)).foregroundStyle(.secondary).font(.callout)
                            }
                            Text(key == "model" ? setup.choice?.name ?? "" :
                                    setup.progress.phases[key]?.params["version"] ?? tr("skipped"))
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                        }.frame(height: 34)
                    }
                }
            }
            Label(tr(setup.issue == nil ? "ready.info" : "error.LAUNCH"), systemImage: "folder")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var footer: some View {
        switch setup.page {
        case .mac:
            LanguagePicker()
            Spacer()
            Button(tr("close")) { NSApp.terminate(nil) }.keyboardShortcut(.cancelAction)
            Button(tr("continue")) { setup.search() }.primaryAction().disabled(!mac.supported)
        case .model:
            Spacer()
            Button(tr(setup.reconfiguring ? "cancel" : "back")) {
                if let finishEngineSetup { finishEngineSetup() } else { setup.back() }
            }.keyboardShortcut(.cancelAction)
            Button(tr("continue")) { showConfirmation = true }.primaryAction().disabled(!setup.canInstall)
        case .install:
            Button(tr("details")) { details = true }
            Spacer()
            if setup.issue != nil {
                if setup.issue == "BREW" {
                    Button(tr("brew.help")) { NSWorkspace.shared.open(URL(string: Language.code == "ru" ? "https://brew.sh/ru/" : "https://brew.sh/")!) }
                }
                Button(tr("back")) { setup.back() }
                Button(tr("retry")) { setup.install() }.primaryAction()
            } else {
                Button(tr(setup.stopping ? "stopping" : "cancel")) { setup.stop() }.disabled(setup.stopping)
            }
        case .done:
            if let backup {
                Button(tr("restore")) { confirmRestore = true }
                    .help(backup.lastPathComponent)
                    .alert(tr("restore.confirm"), isPresented: $confirmRestore) {
                        Button(tr("restore.skip"), role: .cancel) {}
                        Button(tr("restore")) {
                            restoring = true
                            Task {
                                defer { restoring = false }
                                do {
                                    let saved = try PreferencesCopy.read(backup)
                                    try await saved.restore(using: setup.installedCLI)
                                    self.backup = nil
                                    result = "restore.done"
                                } catch { result = "restore.error" }
                            }
                        }
                    } message: { Text(backup.lastPathComponent + "\n" + tr("restore.info")) }
            }
            Spacer()
            Button(tr("readme")) {
                if let file = Language.resources.url(forResource: "Guide", withExtension: "md") {
                    NSWorkspace.shared.open(file)
                }
            }
            Button(tr(setup.reconfiguring ? "done" : "launch")) {
                if let finishEngineSetup { finishEngineSetup() } else { setup.launch() }
            }.primaryAction()
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            let installing = setup.page == .install
            VStack(spacing: installing || setup.page == .model ? 10 : 16) {
                if setup.page != .done {
                    let title = setup.page == .mac ? "welcome" : installing ?
                        (setup.issue == nil ? "progress" : "interrupted") : "choose.title"
                    VStack(spacing: 5) {
                        Text(tr(title)).font(.title.bold())
                        if !installing {
                            Text(setup.page == .mac ? tr("welcome.info", tr("app.name")) :
                                    tr(setup.choice == nil ? "choose.info" :
                                       setup.engine == .omlx && setup.choice?.mtpKind == "mlx" ? "omlx.depth.short" : "found.info"))
                                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 470)
                        }
                    }
                }
                switch setup.page {
                case .mac: checks
                case .model: model
                case .install: installation
                case .done:
                    summary
                        .onAppear {
                            if result == nil { backup = PreferencesCopy.discover(in: Desktop.defaultBackup) }
                        }
                    if let result {
                        Text(tr(result)).foregroundStyle(result == "restore.done" ? Color.green : .red)
                            .multilineTextAlignment(.center).font(.callout)
                    } else if backup != nil {
                        Label(tr("restore.found"), systemImage: "clock.arrow.circlepath").foregroundStyle(.secondary)
                    }
                }
            }.frame(width: 530).padding(.top, installing || setup.page == .model ? 10 : 22)
            Spacer(minLength: 8)
            Divider()
            HStack(spacing: 12) { footer }.disabled(restoring).padding(.horizontal, 20).frame(height: 54)
        }
        .frame(width: 880, height: 490)
        #if !RENDER_TEST
        .background(WindowTitle(title: tr("app.title", tr("app.name"))))
        #endif
        .background(Color.surface(0xf4f5f7, 0x1e1f24, scheme))
        .alert(tr("confirm"), isPresented: $showConfirmation) {
            Button(tr("install.now")) { setup.install() }
            Button(tr("cancel"), role: .cancel) {}
        } message: {
            Text(setup.engine == .omlx ? tr("omlx.confirm") + (setup.omlxTrusted ? "\n" + tr("omlx.trust.help") : "") :
                 tr("confirm.selected-engine", setup.engine.packageName) +
                 (setup.engine == .splash ? "\n" + tr("confirm.splash-draft") : ""))
        }
        .sheet(isPresented: $details) {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("details")).font(.title2.bold())
                ForEach(setup.progress.phases.values.sorted { $0.step < $1.step }, id: \.step) { event in
                    HStack {
                        Text(String(event.step)).foregroundStyle(.secondary).frame(width: 24)
                        Text(tr(event.key))
                        Spacer()
                        Text(rowStatus(event, event.state == .skipped)).foregroundStyle(.secondary)
                    }
                }
                Button(tr("close")) { details = false }.keyboardShortcut(.cancelAction)
            }.padding(24).frame(width: 520)
        }
    }
}

struct MacCheckProgress: View {
    @ObservedObject var setup: SetupSession

    var body: some View {
        ProgressView(tr("check.title"))
            .frame(width: 880, height: 490)
            .task { await setup.checkMac() }
    }
}

struct EngineSetupSheet: View {
    let request: Desktop.EngineSetupRequest
    let finish: () -> Void
    @StateObject private var setup = SetupSession()

    var body: some View {
        if setup.checkingMac {
            MacCheckProgress(setup: setup)
        } else if let mac = setup.mac, mac.supported {
            Installer(mac: mac, setup: setup, finishEngineSetup: finish)
                .interactiveDismissDisabled(setup.active)
                .onDisappear { setup.stop() }
                .task { setup.configureEngine(request.engine, modelPath: request.modelPath) }
        } else {
            VStack(spacing: 16) {
                Text(tr(setup.mac == nil ? "error.SCRIPT" : "check.block"))
                Button(tr("close"), action: finish)
            }.padding(24)
        }
    }
}

private extension View {
    func primaryAction() -> some View {
        self.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.indigoAccent)
    }
}

private struct ActivityRing: View {
    @State private var rotating = false
    var body: some View {
        Circle().trim(from: 0.08, to: 0.84).stroke(Color.indigoAccent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .frame(width: 13, height: 13).rotationEffect(.degrees(rotating ? 360 : 0))
            .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { rotating = true } }
    }
}

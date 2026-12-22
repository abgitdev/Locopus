import SwiftUI
import AppKit

#if LAUNCHER && !RENDER_TEST
@main
struct LocopusDesktop: App {
    @StateObject private var desktop = Desktop()
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Language.preference) private var language = "system"
    @StateObject private var setup = SetupSession()
    @State private var firstRun = SetupSession.needsInstallation
    private var installing: Bool { firstRun && !setup.showDesktop }
    var body: some Scene {
        let _ = language
        Window(Text(installing ? tr("app.title", tr("app.name")) : desktop.panel == nil ? tr("app.name") : tr("control.title", tr("app.name"))), id: "main") {
            if installing {
                if setup.checkingMac {
                    MacCheckProgress(setup: setup)
                } else if let mac = setup.mac {
                    Installer(mac: mac, setup: setup)
                        .id(language)
                        .onDisappear { setup.stop() }
                        .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in setup.stop() }
                } else { Text(tr("error.SCRIPT")).padding(32) }
            } else {
            Launcher(desktop: desktop)
                .id(desktop.removal ? "removal" : language)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    Task { await desktop.refresh() }
                }
                .task {
                    await desktop.refresh(projectList: true)
                    if desktop.snapshot.state != "loading" { UpdateTransaction.acknowledge() }
                    while !Task.isCancelled {
                        do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
                        // A hidden, minimized or fully covered window needs no status; activation refreshes at once.
                        if !desktop.removal, NSApp.occlusionState.contains(.visible) { await desktop.refresh() }
                    }
                }
            }
        }
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(replacing: .appInfo) {
                Button(tr("about.title")) { openWindow(id: "about") }
            }
            CommandGroup(after: .appInfo) {
                Button(tr("readme")) {
                    if let guide = Language.resources.url(forResource: "Guide", withExtension: "md") {
                        NSWorkspace.shared.open(guide)
                    }
                }
                Button(tr("support")) { NSWorkspace.shared.open(AboutLocopus.supportURL) }
            }
        }
        Window(tr("about.title"), id: "about") {
            AboutLocopus(bundle: .main).id(language)
        }
        .windowResizability(.contentSize)

    }
}
#endif

func abbreviated(_ path: String) -> String {
    (path as NSString).abbreviatingWithTildeInPath
}

struct AppIcon: View {
    private static let image: NSImage? = {
        guard let file = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
              let url = Bundle.main.url(forResource: file, withExtension: nil) else { return nil }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        if let image = Self.image {
            Image(nsImage: image).resizable().frame(width: 36, height: 36)
                .accessibilityHidden(true)
        }
    }
}

struct Brand: View {
    var name = tr("app.name")
    var caption = tr("desktop.caption")

    var body: some View {
        HStack(spacing: 9) {
            AppIcon()
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.title3.bold())
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

struct Launcher: View {
    @ObservedObject var desktop: Desktop
    @StateObject var updater = Updater()
    @State var showUpdate = false
    @AppStorage("LocopusRequestRows") var requestRows = 1
    @Environment(\.colorScheme) private var scheme
    var info: Snapshot { desktop.snapshot }

    var body: some View {
        Group {
            if desktop.removal {
                RemovalView(desktop: desktop)
            } else if let panel = desktop.panel {
                controls(panel)
            } else { projects }
        }
        .background(Color.surface(0xf4f5f7, 0x1e1f24, scheme))
        #if !RENDER_TEST
        .background {
            if !desktop.removal {
                WindowTitle(title: desktop.panel == nil ? tr("app.name") : tr("control.title", tr("app.name")))
            }
        }
        #endif
        .disabled(desktop.working)
        .overlay { if desktop.working { ProgressView().padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) } }
        .sheet(item: $desktop.session) { draft in SessionSettings(desktop: desktop, draft: draft) }
        .sheet(isPresented: $desktop.showServers) { ServerUpdates(desktop: desktop) }
        .sheet(item: $desktop.engineSetup, onDismiss: { Task { await desktop.refresh() } }) { request in
            EngineSetupSheet(request: request) { desktop.engineSetup = nil }
        }
        .sheet(isPresented: $showUpdate) {
            UpdateView(updater: updater, cli: desktop.cli) { showUpdate = false }
        }
        .sheet(item: $desktop.picker) { field in SettingEditor(desktop: desktop, field: field) }
        .alert(item: $desktop.confirmation) { item in
            Alert(title: Text(tr("confirm." + item.rawValue, info.familyName)), message: Text(tr("confirm." + item.rawValue + ".info")),
                  primaryButton: .cancel(Text(tr("cancel"))),
                  secondaryButton: .destructive(Text(tr("action." + item.rawValue))) { desktop.confirm(item) })
        }
        .alert(tr("app.name"), isPresented: Binding(get: { desktop.feedback != nil },
              set: { if !$0 { desktop.feedback = nil } })) {
            Button(tr("close")) { desktop.feedback = nil }
        } message: { Text(desktop.feedback ?? "") }
    }

    func indicator(_ large: Bool) -> some View {
        HStack(spacing: 8) {
            Circle().fill(info.state == "ready" ? Color.green : info.active ? .orange : .secondary)
                .frame(width: large ? 14 : 9, height: large ? 14 : 9)
            Text(tr("state." + info.state, info.familyName)).font(large ? .title2.bold() : .body)
        }
    }

    var projects: some View {
        VStack(spacing: 0) {
            HStack { Brand(); Spacer(); indicator(false) }.padding(.horizontal, 20).frame(height: 62)
            Divider()
            Spacer()
            VStack(spacing: 8) {
                Text(tr("project.question")).font(.title.bold())
                Text(tr("project.subtitle")).foregroundStyle(.secondary)
                Text(tr(info.model == "unset" && info.state != "loading" ? "project.setup" : info.active ? "project.live" : "project.off")).font(.callout).foregroundStyle(.secondary)
            }
            VStack(spacing: 14) {
                if desktop.projects.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus").font(.system(size: 32)).foregroundStyle(Color.indigoAccent)
                        Text(tr(info.state == "loading" ? "state.loading" : "project.empty")).foregroundStyle(.secondary)
                    }.frame(height: 128)
                } else {
                    AdaptiveScroll {
                        VStack(spacing: 9) {
                            ForEach(desktop.projects, id: \.self) { path in
                                let selected = path == desktop.selected
                                Button { desktop.selected = path } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: selected ? "folder.fill" : "folder")
                                            .font(.system(size: 25)).foregroundStyle(selected ? Color.indigoAccent : .secondary)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(URL(fileURLWithPath: path).lastPathComponent).font(.title3.weight(.medium))
                                            Text(abbreviated(path)).font(.callout).foregroundStyle(.secondary)
                                        }.lineLimit(1).truncationMode(.middle)
                                        Spacer()
                                        if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.indigoAccent) }
                                    }.padding(.horizontal, 16).frame(height: 62).contentShape(Rectangle())
                                    .background(selected ? Color.indigoAccent.opacity(0.14) : .secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9))
                                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(selected ? Color.indigoAccent : .secondary.opacity(0.24)))
                                }.buttonStyle(.plain).help(path).accessibilityAddTraits(selected ? .isSelected : [])
                            }
                        }.padding(2)
                    }.frame(height: 138)
                }
                Divider()
                HStack(spacing: 10) {
                    Button(action: desktop.chooseFolder) { Label(tr("project.choose"), systemImage: "folder.badge.plus") }
                    Button { desktop.panel = .status } label: { Label(tr("project.manage"), systemImage: "gearshape") }
                    Spacer()
                    Button { desktop.confirmation = .stop } label: { Label(tr("project.stop", info.familyName), systemImage: "power") }
                        .foregroundStyle(.red).disabled(!info.active && info.windows == 0)
                }
            }.padding(16).background(.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(.secondary.opacity(0.15)))
                .padding(.horizontal, 24).padding(.top, 22)
            Spacer()
            Divider()
            HStack {
                Button(tr("close")) {
                    if info.active && info.windows == 0 { desktop.perform(["stop-if-idle"]) }
                    else { NSApp.terminate(nil) }
                }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr(desktop.selected.isEmpty ? "project.first" : "project.open"), action: desktop.openProject)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(.indigoAccent)
                    .disabled(info.state == "loading")
            }.padding(.horizontal, 20).frame(height: 50)
        }.frame(width: 690, height: 500)
    }

    func controls(_ panel: Panel) -> some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Brand().padding(.vertical, 12).padding(.horizontal, 5)
                Divider().padding(.bottom, 6)
                ForEach(Panel.allCases, id: \.self) { item in
                    Button {
                        desktop.panel = item
                        Task { await desktop.refresh() }
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: item.icon).frame(width: 18)
                            Text(item.title).lineLimit(1).minimumScaleFactor(0.9)
                            Spacer()
                        }.padding(.horizontal, 9).frame(height: 33).contentShape(Rectangle())
                            .foregroundStyle(panel == item ? Color.white : .primary)
                            .background(panel == item ? Color.indigoAccent : .clear, in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain)
                }
                Divider().padding(.vertical, 3)
                Button { desktop.removal = true } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "trash").frame(width: 18)
                        Text(tr("remove.sidebar"))
                        Spacer()
                    }.padding(.horizontal, 9).frame(height: 33).contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.red)
                Spacer()
                Divider()
                LanguagePicker().padding(.horizontal, 6)
                Label(tr("version", Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"),
                      systemImage: "info.circle").font(.callout).foregroundStyle(.secondary).padding(7)
            }.padding(12).frame(width: 210).background(Color.surface(0xeceff4, 0x232428, scheme))
            Divider()
            VStack(spacing: 0) {
                ZStack {
                    HStack {
                        Button { desktop.panel = nil } label: { Label(tr("project.back"), systemImage: "arrow.left") }
                            .buttonStyle(.plain).foregroundStyle(.secondary).keyboardShortcut(.cancelAction)
                        Spacer()
                        if desktop.stale {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).help(tr("problem.status"))
                        } else if let time = desktop.refreshedAt {
                            Text(time.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                        Button { Task { await desktop.refresh() } } label: {
                            Image(systemName: "arrow.clockwise").rotationEffect(.degrees(desktop.updating ? 180 : 0))
                                .animation(.easeOut(duration: 0.25), value: desktop.updating)
                        }
                            .buttonStyle(.plain).help(tr("refresh"))
                    }
                    Text(panel.title).font(.title3.bold())
                }.padding(.horizontal, 22).frame(height: 50)
                Divider()
                AdaptiveScroll {
                    VStack(spacing: panel == .model || panel == .status ? 10 : 14) {
                        switch panel {
                        case .status: overview
                        case .model: modelPanel
                        case .permissions: permissionsPanel
                        case .context: contextPanel
                        case .updates: updatesPanel
                        }
                    }.padding(.horizontal, 20).padding(.vertical, 14)
                }.id(panel)
            }
        }.frame(width: 880, height: 515)
    }
}

struct AdaptiveScroll<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        ViewThatFits(in: .vertical) {
            content().fixedSize(horizontal: false, vertical: true)
            ScrollView { content() }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

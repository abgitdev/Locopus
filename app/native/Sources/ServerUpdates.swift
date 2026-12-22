import SwiftUI

struct ServerUpdates: View {
    @ObservedObject var desktop: Desktop
    @State private var versions: [String: String] = [:]
    @State private var previous: [String: String] = [:]
    @State private var busy = true
    @State private var selected = ""
    @State private var rollback = false
    @State private var confirm = false
    @State private var result = ""
    @State private var latest: [String: String] = [:]
    @State private var checking = false
    private var blocked: Bool {
        desktop.stale || !["stopped", "failed"].contains(desktop.snapshot.state) || desktop.snapshot.windows > 0
    }
    private let engines = ["splash", "llama", "omlx"]
    private func name(_ id: String) -> String { Engine(rawValue: id)?.packageName ?? "" }
    private func upToDate(_ id: String) -> Bool { versions[id] != nil && latest[id] == versions[id] }
    // A copy that Homebrew did not install is present but has no version here.
    private func missing(_ id: String) -> Bool {
        versions[id] == nil && (id == "omlx" || Engine(rawValue: id).map(desktop.snapshot.missing) == true)
    }
    private func unsupported(_ id: String) -> Bool { id == "splash" && desktop.snapshot.splashSupported == false }
    private func absence(_ id: String) -> String {
        busy ? "—" : tr(unsupported(id) ? "engine.splash.hardware" : missing(id) ? "servers.missing" : "servers.noBrew")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("servers.manage")).font(.title2.bold())
            Text(tr("servers.note")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(engines, id: \.self) { id in
                Tile {
                    HStack {
                        Text(name(id)).font(.headline)
                        Text(versions[id] ?? absence(id)).monospacedDigit()
                        if versions[id] != nil {
                            if upToDate(id) {
                                Label(tr("servers.latest"), systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green).font(.callout)
                            } else if let newest = latest[id] {
                                Label(tr("servers.available", newest), systemImage: "arrow.down.circle.fill")
                                    .foregroundStyle(.orange).font(.callout)
                            } else if !checking {
                                Text(tr("servers.unchecked")).foregroundStyle(.secondary).font(.callout)
                            }
                        }
                        Spacer()
                        if let value = previous[id] {
                            Button(tr("servers.rollback", value)) { selected = id; rollback = true; confirm = true }
                        }
                        let install = missing(id)
                        Button(tr(install ? "install.now" : "servers.update")) { selected = id; rollback = false; confirm = true }
                            .disabled(versions[id] == nil && (!install || unsupported(id)) || upToDate(id))
                    }
                }.disabled(busy || blocked)
            }
            HStack {
                if busy || checking { ProgressView().controlSize(.small) }
                Text(footer).font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(tr("close")) { desktop.showServers = false }.disabled(busy)
            }
        }.padding(24).frame(width: 540)
        .interactiveDismissDisabled(busy)
        .task { await load(); busy = false; await checkLatest() }
        .alert(tr(rollback ? "servers.restoreConfirm" : versions[selected] == nil ? "servers.install" : "servers.confirm", name(selected)), isPresented: $confirm) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("servers.continue")) {
                busy = true
                Task { await apply() }
            }
        } message: {
            if !rollback && selected != "omlx" && versions[selected] == nil { Text(tr("servers.brew", name(selected))) }
            else { Text(tr(rollback ? "servers.local" : selected == "omlx" ? "servers.omlx" : "servers.risk")) }
        }
    }

    private func apply() async {
        let before = versions[selected]
        do {
            _ = try await desktop.cli.run([rollback ? "restore-engine" : "update-engine", selected])
            await load()
            result = before == nil ? "servers.installed" : versions[selected] == before ? "servers.current" : "servers.done"
        } catch {
            await load()
            result = selected == "omlx" ? "error.OMLX" : versions[selected] == nil ? "servers.install.failed" : "servers.failed"
        }
        busy = false
        await desktop.refresh()
        // An engine installed just now was not checked when the window opened.
        await checkLatest()
    }

    private var footer: String {
        if blocked { return tr("servers.stop") }
        // `brew update` alone can take over a minute on a slow network.
        if busy { return !selected.isEmpty && !rollback ? tr("servers.updating", name(selected)) : tr("servers.wait") }
        if checking && result.isEmpty { return tr("servers.checking") }
        if result.hasPrefix("servers.install") { return tr(result, name(selected)) }
        return tr(result.isEmpty ? "servers.help" : result)
    }

    // Homebrew's local data gives the newest version at once; the formulas Homebrew installs
    // from confirm it within seconds. `brew update` runs only for an actual update.
    private func checkLatest() async {
        checking = true
        for id in ["splash", "llama"] {
            let value = (try? await desktop.cli.text(["engine-latest", id])) ?? ""
            latest[id] = value.isEmpty ? nil : value
        }
        var failed = false
        for id in engines where versions[id] != nil {
            if let value = try? await desktop.cli.text(["engine-latest", id, "online"]), !value.isEmpty {
                latest[id] = value
            } else { failed = true }
        }
        checking = false
        if failed && result.isEmpty { result = "servers.unchecked" }
    }

    private func load() async {
        versions["omlx"] = try? await desktop.cli.text(["omlx-version"])
        for id in ["splash", "llama"] {
            let value = (try? await desktop.cli.text(["engine-version", id])) ?? ""
            let parts = value.split(separator: "|").map(String.init)
            versions[id] = parts.first
            previous[id] = parts.count == 2 ? parts[1] : nil
        }
    }
}

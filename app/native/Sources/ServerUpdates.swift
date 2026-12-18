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
    private var blocked: Bool {
        desktop.stale || !["stopped", "failed"].contains(desktop.snapshot.state) || desktop.snapshot.windows > 0
    }
    private func name(_ id: String) -> String { id == "splash" ? "Splash" : "llama.cpp" }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("servers.manage")).font(.title2.bold())
            Text(tr("servers.note")).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(["splash", "llama"], id: \.self) { id in
                Tile {
                    HStack {
                        Text(name(id)).font(.headline)
                        Text(versions[id] ?? "—").monospacedDigit()
                        Spacer()
                        if let value = previous[id] {
                            Button(tr("servers.rollback", value)) { selected = id; rollback = true; confirm = true }
                        }
                        Button(tr("servers.update")) { selected = id; rollback = false; confirm = true }
                            .disabled(versions[id] == nil)
                    }
                }.disabled(busy || blocked)
            }
            Tile {
                HStack {
                    Text("oMLX").font(.headline)
                    Text(versions["omlx"] ?? "—").monospacedDigit()
                    Spacer()
                    Link(tr("omlx.releases"), destination: Engine.omlxReleases)
                }
            }
            HStack {
                if busy { ProgressView().controlSize(.small) }
                Text(tr(blocked ? "servers.stop" : busy ? "servers.wait" : result.isEmpty ? "servers.help" : result))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button(tr("close")) { desktop.showServers = false }.disabled(busy)
            }
        }.padding(24).frame(width: 540)
        .interactiveDismissDisabled(busy)
        .task { await load(); busy = false }
        .alert(tr(rollback ? "servers.restoreConfirm" : "servers.confirm", name(selected)), isPresented: $confirm) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("servers.continue")) {
                busy = true
                Task {
                    let before = versions[selected]
                    do {
                        _ = try await desktop.cli.run([rollback ? "restore-engine" : "update-engine", selected])
                        await load()
                        result = versions[selected] == before ? "servers.current" : "servers.done"
                    } catch { await load(); result = "servers.failed" }
                    busy = false
                    await desktop.refresh()
                }
            }
        } message: { Text(tr(rollback ? "servers.local" : "servers.risk")) }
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

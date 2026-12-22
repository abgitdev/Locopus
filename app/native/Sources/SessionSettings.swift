import SwiftUI

// Memory limits run from 12 GB to the Mac's memory minus 4 GB for macOS, as in the CLI.
enum MemoryLimit {
    static let range: ClosedRange<Int> = {
        let gigabytes = Int(ProcessInfo.processInfo.physicalMemory >> 30)
        return 12...(gigabytes > 16 ? gigabytes - 4 : 12)
    }()
}

enum ContextSize {
    static let maximum = 1_048_576
    static let presets = ["8K", "16K", "32K", "64K", "96K", "120K", "128K", "192K", "256K", "384K", "512K", "768K", "1M"]

    static func tokens(_ value: String) -> Int? {
        let suffix = value.last?.uppercased()
        let scale = suffix == "K" ? 1024 : suffix == "M" ? 1_000_000 : 1
        let digits = scale == 1 ? value[...] : value.dropLast()
        guard digits.first != "0", digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let count = Int(digits), (1...(maximum / scale)).contains(count) else { return nil }
        return count * scale
    }
}

struct SessionDraft: Identifiable {
    let id = UUID()
    let folder: String
    var context: String
    var mode: String
    let restart: Bool
    static let modes = ["inherit", "default", "plan", "acceptEdits", "auto", "bypassPermissions"]
    var valid: Bool {
        Self.modes.contains(mode) && (ContextSize.tokens(context) ?? 0) >= 1024
    }
    func requiresRestart(_ s: Snapshot) -> Bool {
        restart || s.needsRestart || (s.active &&
            ContextSize.tokens(context) != ContextSize.tokens(s.runningContext ?? s.context))
    }
}

struct SessionSettings: View {
    @ObservedObject var desktop: Desktop
    @State var draft: SessionDraft
    @State private var confirm = false
    private var info: Snapshot { desktop.snapshot }
    private var restart: Bool { draft.requiresRestart(info) }
    private var blocked: Bool { restart && info.windows > 0 }
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(tr("session.title")).font(.title2.bold())
            Label(abbreviated(draft.folder), systemImage: "folder").lineLimit(1).truncationMode(.middle)
            Tile {
                HStack {
                    Text(tr("name." + info.engine)).font(.headline)
                    Spacer()
                    Button(tr("session.change")) { desktop.session = nil; desktop.panel = .model }
                }
                Text(info.modelName).lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                if info.mlx { Text(info.engine == "omlx" ? info.lightningLabel : tr("session.mlx")).font(.callout).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                Text(tr("session.context")).font(.headline)
                Spacer()
                #if RENDER_TEST
                Text(draft.context).monospacedDigit().frame(width: 90, height: 22).background(.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 5))
                #else
                TextField("120K", text: $draft.context).frame(width: 90)
                #endif
                Menu(tr("session.sizes")) {
                    ForEach(ContextSize.presets, id: \.self) { size in Button(size) { draft.context = size } }
                }.fixedSize()
            }
            Picker(tr("session.mode"), selection: $draft.mode) {
                ForEach(SessionDraft.modes, id: \.self) { mode in Text(tr("mode." + mode)).tag(mode) }
            }
            Text(tr("mode." + draft.mode + ".info")).foregroundStyle(draft.mode == "bypassPermissions" ? Color.orange : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            Text(tr(!draft.valid ? "problem.session-context" : blocked ? "restart.help" : restart ? "session.restart" : "session.note"))
                .font(.callout).foregroundStyle(!draft.valid || blocked ? Color.red : .secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(tr("cancel")) { desktop.session = nil }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr(restart ? "action.restart" : "project.terminal")) {
                    if draft.mode == "bypassPermissions" { confirm = true } else { desktop.submit(draft) }
                }.buttonStyle(.borderedProminent).tint(.indigoAccent)
                    .disabled(!draft.valid || blocked || desktop.stale || desktop.working)
            }
        }.padding(24).frame(width: 530)
        .alert(tr("confirm.unrestricted"), isPresented: $confirm) {
            Button(tr("cancel"), role: .cancel) {}
            Button(tr("action.unrestricted"), role: .destructive) { desktop.submit(draft) }
        } message: { Text(tr("mode.bypassPermissions.info")) }
    }
}

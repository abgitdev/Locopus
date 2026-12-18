import SwiftUI

struct UpdateView: View {
    @ObservedObject var updater: Updater
    let cli: LocalCLI
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme

    var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—" }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Brand()
                Spacer()
                Label(tr("upgrade.title"), systemImage: "arrow.down.circle")
                    .foregroundStyle(.secondary)
            }.padding(.horizontal, 24).frame(height: 64)
            Divider()
            Spacer()
            VStack(spacing: 16) {
                Image(systemName: symbol).font(.system(size: 34))
                    .foregroundStyle(updater.phase == .failure ? Color.orange : .indigoAccent)
                Text(tr("upgrade." + updater.phase.rawValue)).font(.title.bold())
                if updater.phase == .available {
                    Text(tr("upgrade.versions", current, updater.version)).foregroundStyle(.secondary)
                    Card(title: tr("upgrade.notes")) {
                        AdaptiveScroll {
                            Text(updater.notes.isEmpty ? tr("upgrade.noNotes") : updater.notes)
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
                        }.frame(height: 128)
                    }
                    Text(tr("upgrade.warning")).font(.callout).foregroundStyle(.secondary)
                } else if updater.phase == .manual, let page = updater.releasePage {
                    Text(tr("upgrade.versions", current, updater.version)).foregroundStyle(.secondary)
                    Link(tr("upgrade.openRelease"), destination: page)
                    Text(tr("upgrade.manualHelp")).multilineTextAlignment(.center).foregroundStyle(.secondary)
                } else if let error = updater.error {
                    Label(tr("upgrade.error." + error.rawValue), systemImage: "exclamationmark.triangle.fill")
                        .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                        .padding(16).background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
                } else if updater.phase == .current {
                    Text(tr("version",current)).foregroundStyle(.secondary)
                } else {
                    let stages: [Updater.Phase] = [.download, .verify, .prepare, .restart, .done]
                    let n = stages.firstIndex(of: updater.phase) ?? 0
                    if updater.phase != .checking {
                        HStack {
                            ForEach(stages, id: \.rawValue) { step in
                                Text(tr("upgrade.step." + step.rawValue))
                                    .foregroundStyle(step == updater.phase ? Color.primary : .secondary)
                                if step != .done { Spacer() }
                            }
                        }.font(.callout)
                    }
                    GeometryReader { area in
                        Capsule().fill(.secondary.opacity(0.18)).overlay(alignment: .leading) {
                            Capsule().fill(Color.indigoAccent).frame(width: area.size.width * Double(n + 1) / 5)
                        }
                    }.frame(height: 6)
                }
            }.frame(width: 564)
            Spacer()
            Divider()
            HStack(spacing: 12) {
                Spacer()
                if !updater.locked {
                    Button(tr(updater.phase == .available ? "upgrade.later" : [.failure, .current, .manual].contains(updater.phase) ? "close" : "cancel")) {
                        updater.cancel()
                        close()
                    }.keyboardShortcut(.cancelAction)
                }
                if updater.phase == .available {
                    Button(tr("upgrade.apply")) { updater.install(cli: cli) }
                        .buttonStyle(.borderedProminent).tint(.indigoAccent).keyboardShortcut(.defaultAction)
                } else if updater.phase == .failure && updater.error != .recovery {
                    Button(tr("retry")) { updater.check() }.buttonStyle(.borderedProminent).tint(.indigoAccent)
                }
            }.padding(.horizontal, 24).frame(height: 54)
        }.frame(width: 880, height: 490).background(Color.surface(0xf4f5f7, 0x1e1f24, scheme))
            .interactiveDismissDisabled()
    }

    var symbol: String {
        switch updater.phase {
        case .failure: return updater.error == .offline ? "wifi.slash" : "exclamationmark.circle"
        case .current, .done: return "checkmark.circle"
        default: return "arrow.down.circle"
        }
    }
}

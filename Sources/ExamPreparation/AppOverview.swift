import AppKit
import SwiftUI

struct AppOverview: View {
    let running: [AppEntry]
    let examApps: ExamApps?
    let refresh: () -> Void
    let refreshing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Apps").font(.headline)
                Spacer()
                Button(action: refresh) {
                    Label("App-Liste aktualisieren", systemImage: "arrow.clockwise")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(.borderless)
                .help("App-Liste aktualisieren")
                .disabled(refreshing)
            }
            if running.isEmpty && examApps == nil {
                ContentUnavailableView("Keine Apps geöffnet", systemImage: "macwindow")
            } else {
                List {
                    if let examApps {
                        examRow(examApps.browser)
                        examRow(examApps.editor)
                    }
                    ForEach(otherApps) { app in
                        row(app.name, icon: NSRunningApplication(processIdentifier: app.id)?.icon,
                            status: examApps == nil ? nil : .close)
                    }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("Apps im Prüfungsmodus")
            }
        }
    }

    private var otherApps: [AppEntry] {
        let candidates = examApps?.appsToClose(from: running) ?? running
        var seen: Set<String> = []
        return candidates.filter { seen.insert($0.bundleIdentifier).inserted }
    }

    private func examRow(_ app: RestorableApp) -> some View {
        let isOpen = running.contains { $0.bundleIdentifier == app.bundleIdentifier }
        return row(app.name, icon: NSWorkspace.shared.icon(forFile: app.bundleURL.path),
                   status: isOpen ? .keepOpen : .launch)
    }

    private func row(_ name: String, icon: NSImage?, status: Status?) -> some View {
        HStack(spacing: 9) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFit()
                } else {
                    Image(systemName: "app")
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 23, height: 23)
            .accessibilityHidden(true)
            Text(name).lineLimit(1)
            Spacer(minLength: 14)
            if let status {
                Text(status.title)
                    .font(.callout)
                    .foregroundStyle(status == .close ? Color.secondary : Color.accentColor)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }

    private enum Status {
        case keepOpen, launch, close

        var title: LocalizedStringKey {
            switch self {
            case .keepOpen: "Bleibt offen"
            case .launch: "Wird geöffnet"
            case .close: "Wird geschlossen"
            }
        }
    }
}

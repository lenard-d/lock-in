import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct AppOverview: View {
    let rows: [ExamAppRow]
    let setAction: (ExamAppAction, RestorableApp) -> Void

    @State private var query = ""
    @State private var selection: Set<String> = []
    @State private var sortOrder = [KeyPathComparator(\ExamAppRow.name, comparator: .localizedStandard)]
    @State private var appSelectionFailed = false

    var body: some View {
        let visible = rows.filter { query.isEmpty || $0.name.localizedStandardContains(query) }.sorted(using: sortOrder)
        let removable = visible.filter { selection.contains($0.id) && $0.hasRemovableRule }

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Apps").font(.system(size: 17, weight: .semibold))
                Spacer()
                TextField("Apps suchen", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 154)
                Button(action: chooseApp) {
                    Label("App hinzufügen", systemImage: "plus")
                        .font(.callout.weight(.medium))
                }
                .buttonStyle(.borderless)
            }
            table(visible)
            HStack {
                Button {
                    removeRules(removable)
                } label: {
                    Label("Ausgewählte Regeln entfernen", systemImage: "minus")
                        .labelStyle(.iconOnly)
                }
                .disabled(removable.isEmpty)
                .help("Entfernt gespeicherte Regeln. Laufende Apps bleiben in der Liste.")
                Spacer()
                Text(visible.count == 1 ? "1 App" : "\(visible.count) Apps")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .onChange(of: query) { _, _ in selection.removeAll() }
        .onDeleteCommand { removeRules(removable) }
        .alert("App konnte nicht hinzugefügt werden", isPresented: $appSelectionFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Wähle eine macOS-App, die du im Prüfungsmodus verwenden möchtest.")
        }
    }

    private func table(_ visible: [ExamAppRow]) -> some View {
        Table(visible, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("App", value: \.name) { row in
                HStack(spacing: 7) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: row.app.bundleURL.path))
                        .resizable().scaledToFit()
                        .frame(width: 20, height: 20)
                        .accessibilityHidden(true)
                    Text(row.name).lineLimit(1).help(row.name)
                }
            }
            .width(min: 153, ideal: 170, max: 188)
            TableColumn("Regel", value: \.rule, content: rulePicker)
                .width(min: 114, ideal: 126, max: 146)
            TableColumn("Status", value: \.status) { row in
                Text(row.status).foregroundStyle(.secondary)
            }
            .width(min: 94, ideal: 120)
        }
        .tableStyle(.bordered)
        .alternatingRowBackgrounds()
        .accessibilityLabel("Apps im Prüfungsmodus")
        .contextMenu(forSelectionType: String.self) { ids in
            let editable = visible.filter { ids.contains($0.id) && $0.role == nil }
            if !editable.isEmpty {
                ForEach(ExamAppAction.allCases, id: \.self) { action in
                    Button(action.title) {
                        for row in editable { setAction(action, row.app) }
                    }
                }
            }
        }
        .overlay {
            if visible.isEmpty {
                Text(query.isEmpty ? "Keine Apps geöffnet" : "Keine Apps gefunden")
                    .foregroundStyle(.secondary)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(.rect(cornerRadius: 10))
    }

    @ViewBuilder
    private func rulePicker(_ row: ExamAppRow) -> some View {
        if row.role != nil {
            Text(row.rule)
        } else {
            Menu {
                ForEach(ExamAppAction.allCases, id: \.self) { action in
                    Button {
                        setAction(action, row.app)
                    } label: {
                        if action == row.action {
                            Label(action.title, systemImage: "checkmark")
                        } else {
                            Text(action.title)
                        }
                    }
                }
            } label: {
                Text(row.rule)
            }
            .menuStyle(.borderlessButton)
            .controlSize(.small)
            .fixedSize()
            .accessibilityLabel("Regel für \(row.name), \(row.rule)")
        }
    }

    private func removeRules(_ selected: [ExamAppRow]) {
        for row in selected { setAction(.close, row.app) }
        selection.subtract(selected.map(\.id))
    }

    private func chooseApp() {
        guard let window = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow else { return }
        let panel = NSOpenPanel()
        panel.directoryURL = URL.applicationDirectory
        panel.allowedContentTypes = [.applicationBundle]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.treatsFilePackagesAsDirectories = false
        panel.prompt = "Hinzufügen"
        panel.beginSheetModal(for: window) { response in
            guard response == .OK else { return }
            guard let url = panel.url, let app = RunningApps.selectableApp(at: url) else {
                appSelectionFailed = true
                return
            }
            if rows.first(where: { $0.id == app.bundleIdentifier })?.action ?? .close == .close {
                setAction(.open, app)
            }
        }
    }
}

private extension ExamAppRow {
    var name: String { app.name }
    var rule: String { action.title }

    var status: String {
        switch role {
        case .browser: "Browser"
        case .editor: "IDE"
        case nil: isRunning ? "Läuft" : "Nicht geöffnet"
        }
    }
}

private extension ExamAppAction {
    var title: String {
        switch self {
        case .open: "Öffnen"
        case .keepOpen: "Offen lassen"
        case .close: "Schließen"
        }
    }
}

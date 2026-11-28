import AppKit
import SwiftUI

@MainActor
final class PreparationDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PreparationApp: App {
    @NSApplicationDelegateAdaptor(PreparationDelegate.self) private var delegate

    var body: some Scene {
        Window("Rast", id: "preparation") {
            PreparationView()
                .frame(minWidth: 485, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 555, height: 590)
    }
}

struct PreparationView: View {
    @AppStorage("examBrowser") private var browserID = ""
    @AppStorage("examEditor") private var editorID = ""
    @State private var browsers: [RestorableApp] = []
    @State private var editors: [RestorableApp] = []
    @State private var runningApps: [AppEntry] = []
    @State private var session: ExamSession?
    @State private var sessionLoaded = false
    @State private var sessionProblem: String?
    @State private var actionMessage: String?
    @State private var actionProblem = false
    @State private var working = false
    @State private var disconnectTailscale = true
    @State private var vpnState: VPNState?
    @State private var refreshingVPN = false

    private let store = SessionStore.local
    private let tailscale = Tailscale()
    private let workspace = NSWorkspace.shared.notificationCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            modeHeader

            if let sessionProblem {
                feedback(sessionProblem, isProblem: true)
            } else if let actionMessage {
                feedback(actionMessage, isProblem: actionProblem)
            }

            if let session {
                activeSummary(session)
            } else {
                preparationControls
                Divider()
                AppOverview(running: runningApps, examApps: examApps,
                            refresh: refresh, refreshing: working || refreshingVPN)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
        .task {
            refreshSetup()
            loadSession()
            await refreshVPN()
        }
        .onReceive(workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refreshApps() }
        .onReceive(workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refreshApps() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSetup()
            Task { await refreshVPN() }
        }
    }

    @ViewBuilder
    private var modeHeader: some View {
        let shape = RoundedRectangle(cornerRadius: 20)
        if #available(macOS 26, *) {
            modeControl.glassEffect(.regular, in: shape)
        } else {
            modeControl.background(.regularMaterial, in: shape)
        }
    }

    private var modeControl: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().scaledToFit()
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Prüfungsmodus").font(.title2.weight(.semibold))
                Text(modeDescription).font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Toggle("Prüfungsmodus", isOn: Binding(
                get: { session != nil },
                set: { active in Task { await changeMode(to: active) } }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.large)
            .accessibilityHint(modeDescription)
            .disabled(working || refreshingVPN || !sessionLoaded || (session == nil && examApps == nil))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var modeDescription: String {
        if let session {
            if session.hasPendingChanges {
                return "Ausschalten öffnet beendete Apps und stellt Tailscale bei Bedarf wieder her."
            }
            return "Der Prüfungsmodus ist eingeschaltet."
        }
        if examApps == nil {
            return "Wähle zuerst Browser und Entwicklungsumgebung."
        }
        return "Öffnet Browser und Editor. Schließt die übrigen Apps."
    }

    private func feedback(_ message: String, isProblem: Bool) -> some View {
        Label(message, systemImage: isProblem ? "exclamationmark.triangle" : "checkmark.circle")
            .font(.callout)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private func activeSummary(_ session: ExamSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Vor der Prüfung").font(.headline)
            Text("Schließe Webseiten und Projekte, die du in der Prüfung nicht verwenden darfst.")
                .fixedSize(horizontal: false, vertical: true)
            Text("Schließe diese App vor Prüfungsbeginn. Öffne sie danach erneut und schalte den Prüfungsmodus aus.")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if session.hasPendingChanges {
                Divider().padding(.vertical, 4)
                Text("Beim Ausschalten").font(.headline)
                if !session.apps.isEmpty {
                    Text(session.apps.count == 1 ? "1 App öffnen" : "\(session.apps.count) Apps öffnen")
                }
                if session.reconnectTailscale {
                    Text("Tailscale wieder verbinden")
                }
            }
            Spacer(minLength: 0)
            Button("Rast schließen") { NSApplication.shared.terminate(nil) }
                .disabled(working)
        }
    }

    private var preparationControls: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                setupPicker("Browser", prompt: "Browser wählen", selection: $browserID, choices: browsers)
                setupPicker("Entwicklungsumgebung", prompt: "Editor wählen", selection: $editorID, choices: editors)
            }
            HStack {
                Toggle("Tailscale trennen", isOn: $disconnectTailscale)
                    .toggleStyle(.checkbox)
                    .disabled(vpnState == .unavailable)
                Spacer()
                Text(vpnState?.rawValue ?? "Status wird geprüft …")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(working)
    }

    private func setupPicker(_ label: LocalizedStringKey, prompt: LocalizedStringKey,
                             selection: Binding<String>, choices: [RestorableApp]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.callout.weight(.medium))
                .accessibilityHidden(true)
            Picker(label, selection: availableChoice(selection, in: choices)) {
                Text(prompt).tag("")
                ForEach(choices, id: \.bundleIdentifier) { app in
                    Text(app.name).tag(app.bundleIdentifier)
                }
            }
            .labelsHidden()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func availableChoice(_ saved: Binding<String>, in choices: [RestorableApp]) -> Binding<String> {
        Binding(
            get: { choices.contains { $0.bundleIdentifier == saved.wrappedValue } ? saved.wrappedValue : "" },
            set: { saved.wrappedValue = $0 }
        )
    }

    private var examApps: ExamApps? {
        guard let browser = browsers.first(where: { $0.bundleIdentifier == browserID }),
              let editor = editors.first(where: { $0.bundleIdentifier == editorID }) else { return nil }
        return ExamApps(browser: browser, editor: editor)
    }

    private func loadSession() {
        do {
            session = try store.load()
            sessionLoaded = true
            sessionProblem = nil
        } catch {
            sessionLoaded = false
            sessionProblem = "Der gespeicherte Prüfungsmodus konnte nicht gelesen werden."
        }
    }

    @discardableResult
    private func saveSession(_ next: ExamSession?) -> Bool {
        do {
            try store.save(next)
            session = next
            sessionProblem = nil
            return true
        } catch {
            sessionProblem = "Der Prüfungsmodus konnte nicht gespeichert werden. Versuche es erneut."
            return false
        }
    }

    private func refreshApps() {
        runningApps = RunningApps.snapshot()
    }

    private func refresh() {
        refreshSetup()
        loadSession()
        Task { await refreshVPN() }
    }

    private func refreshSetup() {
        browsers = RunningApps.browsers()
        editors = RunningApps.editors()
        refreshApps()
    }

    private func refreshVPN() async {
        guard !working, !refreshingVPN else { return }
        refreshingVPN = true
        vpnState = await readVPN()
        refreshingVPN = false
    }

    private func readVPN() async -> VPNState {
        let client = tailscale
        return await Task.detached { client.status() }.value
    }

    private func setVPN(connected: Bool) async -> Tailscale.Result {
        let client = tailscale
        let result = await Task.detached { await client.setConnected(connected) }.value
        vpnState = result.state
        return result
    }

    private func changeMode(to active: Bool) async {
        guard !working, !refreshingVPN, sessionLoaded, active != (session != nil) else { return }
        working = true
        defer { working = false }
        actionMessage = nil
        sessionProblem = nil
        if active {
            await beginExam()
        } else if let session {
            await endExam(session)
        }
    }

    private func beginExam() async {
        guard let examApps else { return }
        let failures = await examApps.openRequired(using: RunningApps.reopen)
        guard failures.isEmpty else {
            showResult(["Konnte nicht geöffnet werden: \(failures.joined(separator: ", "))."], success: "")
            return
        }

        let stateBefore = disconnectTailscale ? await readVPN() : vpnState
        vpnState = stateBefore
        let reconnect = disconnectTailscale && stateBefore == .connected
        let targets = examApps.appsToClose(from: RunningApps.snapshot())
        let records = RunningApps.restorationRecords(for: targets)
        var journal = ExamSession(apps: records, reconnectTailscale: reconnect)
        guard saveSession(journal) else { return }

        let accepted = RunningApps.requestQuit(targets)
        journal.apps = journal.apps.filter { accepted.contains($0.bundleIdentifier) }
        saveSession(journal)

        var issues: [String] = []
        if reconnect {
            if let problem = await setVPN(connected: false).message {
                issues.append(problem)
            }
        } else if disconnectTailscale, stateBefore != .disconnected, stateBefore != .unavailable {
            issues.append("Prüfe Tailscale im Menü. Der Verbindungsstatus war unklar.")
        }

        for _ in 0..<10 {
            if !targets.contains(where: RunningApps.isRunning) { break }
            try? await Task.sleep(for: .milliseconds(350))
        }
        let stillOpen = targets.filter { RunningApps.isRunning(bundleIdentifier: $0.bundleIdentifier) }.map(\.name)
        if !stillOpen.isEmpty {
            issues.append("Noch geöffnet: \(stillOpen.joined(separator: ", ")).")
        }
        refreshApps()
        showResult(issues, success: "Vorbereitung abgeschlossen.")
    }

    private func endExam(_ saved: ExamSession) async {
        var remaining = saved
        var issues: [String] = []
        if remaining.reconnectTailscale {
            let result = await setVPN(connected: true)
            remaining.reconnectTailscale = result.state != .connected
            if remaining.reconnectTailscale {
                issues.append(result.message ?? "Tailscale ist noch getrennt.")
            }
        }

        await remaining.restoreApps(using: RunningApps.reopen)
        if !remaining.apps.isEmpty {
            issues.append("Noch zu öffnen: \(remaining.apps.map(\.name).joined(separator: ", ")).")
        }
        saveSession(remaining.hasPendingChanges ? remaining : nil)
        refreshApps()
        showResult(issues, success: "Vorherigen Zustand wiederhergestellt.")
    }

    private func showResult(_ issues: [String], success: String) {
        actionProblem = !issues.isEmpty
        actionMessage = actionProblem ? issues.joined(separator: " ") : success
    }
}

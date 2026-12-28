import AppKit
import SwiftUI

private let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Lock In"

@MainActor
final class PreparationDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct PreparationApp: App {
    @NSApplicationDelegateAdaptor(PreparationDelegate.self) private var delegate

    var body: some Scene {
        Window(appName, id: "preparation") {
            PreparationView()
                .frame(minWidth: 480, minHeight: 425)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 580, height: 500)
    }
}

struct PreparationView: View {
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("examBrowser") private var browserID = ""
    @AppStorage("examEditor") private var editorID = ""
    @AppStorage("examAppRules") private var appRules = ExamAppRules()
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
    // macOS sends no launch or quit notification for menu bar apps, so observe the list itself.
    private static let runningAppsChanges = NSWorkspace.shared
        .publisher(for: \.runningApplications, options: [.new])
        .debounce(for: .milliseconds(200), scheduler: DispatchQueue.main)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            modeHeader
            Divider()

            if let sessionProblem {
                feedback(sessionProblem, isProblem: true)
                    .padding(.top, 12)
            } else if let actionMessage {
                feedback(actionMessage, isProblem: actionProblem)
                    .padding(.top, 12)
            }

            if let session {
                // Many open apps and a message can need more room than the smallest window has.
                ViewThatFits(in: .vertical) {
                    sessionView(session)
                    ScrollView { sessionView(session) }
                }
            } else {
                preparationControls
                AppOverview(rows: examApps.overview(from: runningApps)) { action, app in
                    appRules.setAction(action, for: app)
                }
                .disabled(working)
            }
        }
        .tint(colorScheme == .dark
              ? Color(red: 0.61, green: 0.84, blue: 0.77)
              : Color(red: 0.10, green: 0.38, blue: 0.31))
        .padding(.horizontal, 24)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .background(Color(nsColor: .windowBackgroundColor))
        .task {
            refreshSetup()
            loadSession()
            await refreshVPN()
        }
        .onReceive(Self.runningAppsChanges) { _ in refreshApps() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSetup()
            Task { await refreshVPN() }
        }
    }

    private var modeHeader: some View {
        HStack(spacing: 13) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable().scaledToFit()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Prüfungsmodus").font(.system(size: 24, weight: .semibold))
                if session == nil && !examApps.isReady {
                    Text("Wähle Browser und IDE.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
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
            .disabled(working || refreshingVPN || !sessionLoaded || (session == nil && !examApps.isReady))
        }
        .padding(.bottom, 14)
    }

    private var modeDescription: String {
        if let session {
            if session.hasPendingChanges {
                return "Ausschalten öffnet beendete Apps und stellt Tailscale bei Bedarf wieder her."
            }
            return "Der Prüfungsmodus ist eingeschaltet."
        }
        if !examApps.isReady {
            return "Wähle zuerst Browser und Entwicklungsumgebung."
        }
        return "Öffnet und schließt Apps nach deiner Auswahl."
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
            Button("\(appName) schließen") { NSApplication.shared.terminate(nil) }
                .disabled(working)
        }
    }

    private func sessionView(_ session: ExamSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if examApps.isReady && session.restoring != true {
                openAppsCheck
            }
            activeSummary(session)
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var openAppsCheck: some View {
        let names = appsStillOpen.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 8) {
            if names.isEmpty {
                Label("Alle Apps, die du schließen wolltest, sind geschlossen.", systemImage: "checkmark.circle")
            } else {
                Label("Noch geöffnet", systemImage: "exclamationmark.triangle").font(.headline)
                Text(names).lineLimit(3).help(names)
                Text("Sichere offene Dokumente in diesen Apps. Die Liste aktualisiert sich von selbst.")
                    .foregroundStyle(.secondary)
                Button("Erneut schließen") { Task { await closeRemainingApps() } }
                    .disabled(working)
            }
            Divider().padding(.vertical, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var appsStillOpen: [String] {
        RunningApps.uniqueApps(in: examApps.appsToClose(from: runningApps)).map(\.name)
    }

    private var preparationControls: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 20) {
                setupPicker("Browser", prompt: "Browser wählen", selection: $browserID, choices: browsers)
                setupPicker("IDE", prompt: "IDE wählen", selection: $editorID, choices: editors)
            }
            HStack(spacing: 8) {
                Toggle("Tailscale trennen", isOn: $disconnectTailscale)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(vpnState == .unavailable)
                Text(vpnState?.rawValue ?? "Status wird geprüft …")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 15)
        .disabled(working)
    }

    private func setupPicker(_ label: LocalizedStringKey, prompt: LocalizedStringKey,
                             selection: Binding<String>, choices: [RestorableApp]) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.callout.weight(.medium))
                .accessibilityHidden(true)
            Picker(label, selection: availableChoice(selection, in: choices)) {
                Text(prompt).tag("")
                ForEach(choices, id: \.bundleIdentifier) { app in
                    Text(app.name).tag(app.bundleIdentifier)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func availableChoice(_ saved: Binding<String>, in choices: [RestorableApp]) -> Binding<String> {
        Binding(
            get: { choices.contains { $0.bundleIdentifier == saved.wrappedValue } ? saved.wrappedValue : "" },
            set: { saved.wrappedValue = $0 }
        )
    }

    private var examApps: ExamApps {
        ExamApps(browser: browsers.first { $0.bundleIdentifier == browserID },
                 editor: editors.first { $0.bundleIdentifier == editorID },
                 rules: appRules)
    }

    private func loadSession() {
        do {
            session = try store.load()
            sessionLoaded = true
            sessionProblem = nil
        } catch {
            sessionLoaded = false
            sessionProblem = "\(appName) konnte die gespeicherte Sitzung nicht lesen."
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
            sessionProblem = "\(appName) konnte die Sitzung nicht speichern. Versuche es erneut."
            return false
        }
    }

    private func refreshApps() {
        runningApps = RunningApps.snapshot()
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
        let examApps = examApps
        guard examApps.isReady else { return }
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

        await waitForQuit(targets)
        // The session view lists the apps that are still open, so the message does not repeat them.
        guard !issues.isEmpty || appsStillOpen.isEmpty else { return }
        showResult(issues, success: "Vorbereitung abgeschlossen.")
    }

    private func closeRemainingApps() async {
        guard !working, var next = session else { return }
        working = true
        defer { working = false }
        actionMessage = nil
        let targets = examApps.appsToClose(from: RunningApps.snapshot())
        next.close(RunningApps.restorationRecords(for: targets), save: saveSession) {
            RunningApps.requestQuit(targets)
        }
        await waitForQuit(targets)
    }

    private func waitForQuit(_ targets: [AppEntry]) async {
        for _ in 0..<10 {
            if !targets.contains(where: RunningApps.isRunning) { break }
            try? await Task.sleep(for: .milliseconds(350))
        }
        refreshApps()
    }

    private func endExam(_ saved: ExamSession) async {
        var remaining = saved
        // Save this first. Apps that open again now must not appear as "still open", also after a crash.
        remaining.restoring = true
        saveSession(remaining)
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
        showResult(issues, success: "Prüfungsmodus ausgeschaltet.")
    }

    private func showResult(_ issues: [String], success: String) {
        actionProblem = !issues.isEmpty
        actionMessage = actionProblem ? issues.joined(separator: " ") : success
    }
}

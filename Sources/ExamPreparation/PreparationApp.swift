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
            LockInView()
                .frame(minWidth: 480, minHeight: 425)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 580, height: 500)
    }
}

struct LockInView: View {
    // A running session keeps its mode. Without one, always start with the stricter exam mode,
    // so that a study day cannot leave study rules active for the next exam.
    @State private var mode = (try? SessionStore.local.load())?.mode ?? .exam

    var body: some View {
        // The new identity makes the view read the saved choices of the other mode.
        PreparationView(mode: $mode).id(mode)
    }
}

struct PreparationView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Binding private var mode: LockInMode
    @AppStorage private var browserID: String
    @AppStorage private var editorID: String
    @AppStorage private var appRules: ExamAppRules
    @State private var browsers: [RestorableApp] = []
    @State private var editors: [RestorableApp] = []
    @State private var runningApps: [AppEntry] = []
    @State private var session: ExamSession?
    @State private var sessionLoaded = false
    @State private var sessionProblem: String?
    @State private var actionMessage: String?
    @State private var actionProblem = false
    @State private var working = false
    @State private var disconnectTailscale: Bool
    @State private var vpnState: VPNState?
    @State private var refreshingVPN = false

    private let store = SessionStore.local
    private let tailscale = Tailscale()
    private let workspace = NSWorkspace.shared.notificationCenter

    init(mode: Binding<LockInMode>) {
        let current = mode.wrappedValue
        _mode = mode
        _browserID = AppStorage(wrappedValue: "", current.storageKey("Browser"))
        _editorID = AppStorage(wrappedValue: "", current.storageKey("Editor"))
        _appRules = AppStorage(wrappedValue: Self.initialRules(for: current), current.storageKey("AppRules"))
        _disconnectTailscale = State(initialValue: current == .exam)
    }

    /// Tailscale is a menu bar app. Without this visible rule, study mode would ask it to quit.
    private static func initialRules(for mode: LockInMode) -> ExamAppRules {
        var rules = ExamAppRules()
        if mode == .study, let tailscale = RunningApps.selectableApp(at: URL(filePath: "/Applications/Tailscale.app")) {
            rules.setAction(.keepOpen, for: tailscale)
        }
        return rules
    }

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
                activeSummary(session)
                    .padding(.top, 14)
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
        .onReceive(workspace.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in refreshApps() }
        .onReceive(workspace.publisher(for: NSWorkspace.didTerminateApplicationNotification)) { _ in refreshApps() }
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
                Text(mode.title).font(.system(size: 24, weight: .semibold))
                if session == nil && !examApps.isReady {
                    Text(mode == .exam ? "Wähle Browser und IDE." : "Wähle einen Browser.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 6)
            Toggle(mode.title, isOn: Binding(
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
            return "Der \(mode.title) ist eingeschaltet."
        }
        if !examApps.isReady {
            return mode == .exam ? "Wähle zuerst Browser und Entwicklungsumgebung." : "Wähle zuerst einen Browser."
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
            if mode == .exam {
                Text("Vor der Prüfung").font(.headline)
                Text("Schließe Webseiten und Projekte, die du in der Prüfung nicht verwenden darfst.")
                    .fixedSize(horizontal: false, vertical: true)
                Text("Schließe diese App vor Prüfungsbeginn. Öffne sie danach erneut und schalte den Prüfungsmodus aus.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Zeit zum Lernen").font(.headline)
                Text("Du kannst diese App schließen. Öffne sie nach dem Lernen erneut und schalte den Lernmodus aus.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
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

    private var preparationControls: some View {
        VStack(alignment: .leading, spacing: 11) {
            Picker("Modus", selection: $mode) {
                Text("Prüfung").tag(LockInMode.exam)
                Text("Lernen").tag(LockInMode.study)
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            HStack(spacing: 20) {
                setupPicker("Browser", prompt: "Browser wählen", selection: $browserID, choices: browsers)
                setupPicker("IDE", prompt: mode == .exam ? "IDE wählen" : "Ohne IDE", selection: $editorID, choices: editors)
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
                 rules: appRules,
                 mode: mode)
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
        var journal = ExamSession(mode: mode, apps: records, reconnectTailscale: reconnect)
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
        let stillOpen = targets.filter { RunningApps.isRunning(bundleIdentifier: $0.app.bundleIdentifier) }.map { $0.app.name }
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
        showResult(issues, success: "\(mode.title) ausgeschaltet.")
        // The window can stay open until the next exam, so study rules must not stay selected.
        if session == nil { mode = .exam }
    }

    private func showResult(_ issues: [String], success: String) {
        actionProblem = !issues.isEmpty
        actionMessage = actionProblem ? issues.joined(separator: " ") : success
    }
}

private extension LockInMode {
    var title: String {
        switch self {
        case .exam: "Prüfungsmodus"
        case .study: "Lernmodus"
        }
    }
}

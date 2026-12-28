import Foundation
import Testing
@testable import ExamPreparation

private let idea = appEntry(1, "IntelliJ IDEA", "com.jetbrains.intellij")
private let zen = appEntry(2, "Zen", "app.zen-browser.zen")
private let safari = appEntry(3, "Safari", "com.apple.Safari")
private let mail = appEntry(4, "Mail", "com.apple.mail")
private let code = appEntry(5, "Visual Studio Code", "com.microsoft.VSCode")

@Test func closesTheOtherEditorBrowserAndAppsRunningAtActivation() {
    let exam = ExamApps(browser: zen.app, editor: code.app)
    #expect(exam.appsToClose(from: [idea, zen, safari, mail, code]).map(\.id) == [idea.id, safari.id, mail.id])

    let changed = ExamApps(browser: safari.app, editor: idea.app)
    #expect(changed.appsToClose(from: [idea, zen, safari, mail, code]).map(\.id) == [zen.id, mail.id, code.id])
}

@MainActor
@Test func opensSelectedAppsEvenWhenNeitherWasRunning() async {
    let exam = ExamApps(browser: zen.app, editor: code.app)
    let running = [mail, safari]
    var opened: [String] = []
    let failures = await exam.openRequired { app in
        opened.append(app.bundleIdentifier)
        return true
    }
    #expect(failures.isEmpty)
    #expect(opened == [code.app.bundleIdentifier, zen.app.bundleIdentifier])
    #expect(exam.appsToClose(from: running).map(\.id) == [mail.id, safari.id])
}

@MainActor
@Test func reportsWhichRequiredAppFailedToOpen() async {
    var rules = ExamAppRules()
    rules.setAction(.open, for: mail.app)
    let exam = ExamApps(browser: zen.app, editor: idea.app, rules: rules)
    let failures = await exam.openRequired { $0.bundleIdentifier == zen.app.bundleIdentifier }
    #expect(failures == [idea.app.name, mail.app.name])
}

@Test @MainActor func appliesAllThreeAppActions() async throws {
    var rules = ExamAppRules()
    rules.setAction(.open, for: idea.app)
    rules.setAction(.open, for: zen.app)
    rules.setAction(.keepOpen, for: safari.app)
    let savedRules = try #require(ExamAppRules(rawValue: rules.rawValue))
    let exam = ExamApps(browser: zen.app, editor: code.app, rules: savedRules)

    var opened: [RestorableApp] = []
    let failures = await exam.openRequired { app in
        opened.append(app)
        return true
    }
    #expect(failures.isEmpty)
    #expect(opened == [code.app, zen.app, idea.app])
    #expect(exam.appsToClose(from: [zen, code, idea, mail, safari]).map(\.id) == [mail.id])
}

@Test func examModeKeepsTheChoicesOfEarlierVersions() {
    #expect(["Browser", "Editor", "AppRules"].map(LockInMode.exam.storageKey)
        == ["examBrowser", "examEditor", "examAppRules"])
}

@Test func studyModeWorksWithoutAnIDE() {
    #expect(ExamApps(browser: zen.app, editor: nil, mode: .study).isReady)
    #expect(!ExamApps(browser: nil, editor: code.app, mode: .study).isReady)
    #expect(!ExamApps(browser: zen.app, editor: nil).isReady)

    let study = ExamApps(browser: zen.app, editor: nil, mode: .study)
    #expect(study.appsToClose(from: [zen, code, mail]).map(\.id) == [code.id, mail.id])
}

@Test func closeResetsAnAppToDefault() throws {
    var rules = ExamAppRules()
    rules.setAction(.keepOpen, for: mail.app)
    rules.setAction(.close, for: mail.app)

    let savedRules = try #require(ExamAppRules(rawValue: rules.rawValue))
    #expect(savedRules.action(for: mail.app.bundleIdentifier) == .close)
    #expect(savedRules.configuredApps.isEmpty)
}

@Test func overviewCombinesRequiredRunningAndConfiguredApps() throws {
    var rules = ExamAppRules()
    rules.setAction(.open, for: idea.app)
    rules.setAction(.keepOpen, for: mail.app)
    let exam = ExamApps(browser: safari.app, editor: code.app, rules: rules)
    let rows = exam.overview(from: [mail, mail, safari])

    #expect(rows.count == 4)
    let browser = try #require(rows.first { $0.id == safari.app.bundleIdentifier })
    #expect(browser.role == .browser)
    #expect(browser.isRunning)
    #expect(browser.action == .open)
    #expect(!browser.hasRemovableRule)

    let editor = try #require(rows.first { $0.id == code.app.bundleIdentifier })
    #expect(editor.role == .editor)
    #expect(!editor.isRunning)
    #expect(editor.action == .open)

    let added = try #require(rows.first { $0.id == idea.app.bundleIdentifier })
    #expect(!added.isRunning)
    #expect(added.hasRemovableRule)
    let kept = try #require(rows.first { $0.id == mail.app.bundleIdentifier })
    #expect(kept.isRunning)
    #expect(kept.action == .keepOpen)
}

private func appEntry(_ id: Int32, _ name: String, _ bundleIdentifier: String) -> AppEntry {
    AppEntry(id: id, app: RestorableApp(name: name, bundleIdentifier: bundleIdentifier,
                                      bundleURL: URL(filePath: "/Applications/\(name).app")))
}

@Test func recognizesVPNStateWithoutTreatingUnknownAsDisconnected() {
    #expect(VPNState(statusLine: "Connected") == .connected)
    #expect(VPNState(statusLine: "Disconnected ") == .disconnected)
    #expect(VPNState(statusLine: "No service") == .unknown)
}

@Test func disconnectVerifiesVPNAfterSendingDown() async {
    let fixture = FakeVPN()
    let client = Tailscale(executable: "/fixture/Tailscale", run: fixture.run)
    let result = await client.setConnected(false)
    #expect(result.state == .disconnected)
    #expect(result.message == nil)
    #expect(fixture.sentCommands == ["down"])
}

@Test func reconnectKeepsOriginalSettings() async {
    let fixture = FakeVPN(initial: "Disconnected")
    let client = Tailscale(executable: "/fixture/Tailscale", run: fixture.run)
    let result = await client.setConnected(true)
    #expect(result.state == .connected)
    #expect(result.message == nil)
    #expect(fixture.sentCommands == ["up"])
}

@Test func keepsFailureVisibleWhenVPNOnDemandReconnects() async {
    let fixture = FakeVPN(reconnectAfterDown: true)
    let client = Tailscale(executable: "/fixture/Tailscale", run: fixture.run)
    let result = await client.setConnected(false)
    #expect(result.state == .connected)
    #expect(result.message != nil)
}

@Test func onlyStudyModeKeepsTailscaleOpenByDefault() {
    let tailscale = appEntry(6, "Tailscale", "io.tailscale.ipn.macsys")
    func closed(in mode: LockInMode) -> [pid_t] {
        let rules = ExamAppRules(initialFor: mode, tailscale: tailscale.app)
        return ExamApps(browser: zen.app, editor: code.app, rules: rules, mode: mode)
            .appsToClose(from: [zen, code, mail, tailscale]).map(\.id)
    }
    #expect(closed(in: .study) == [mail.id])
    #expect(closed(in: .exam) == [mail.id, tailscale.id])

    // The user can remove the default rule.
    var rules = ExamAppRules(initialFor: .study, tailscale: tailscale.app)
    rules.setAction(.close, for: tailscale.app)
    #expect(rules.configuredApps.isEmpty)
}

@Test func absentVPNDoesNotRunACommand() async {
    let client = Tailscale(executable: nil) { _, _, _ in
        Issue.record("No command should run without a Tailscale installation")
        return .init(succeeded: false, text: "")
    }
    #expect(client.status() == .unavailable)
    let result = await client.setConnected(false)
    #expect(result.state == .unavailable)
    #expect(result.message != nil)
}

private final class FakeVPN: @unchecked Sendable {
    private let lock = NSLock()
    private var status: String
    private var commands: [String] = []
    private let reconnectAfterDown: Bool

    init(initial: String = "Connected", reconnectAfterDown: Bool = false) {
        status = initial
        self.reconnectAfterDown = reconnectAfterDown
    }

    var sentCommands: [String] { lock.withLock { commands } }

    func run(_ executable: String, _ arguments: [String], _ environment: [String: String]) -> Tailscale.CommandOutput {
        lock.withLock {
            if executable == "/usr/sbin/scutil" {
                let lastStatus = status
                if status == "Disconnected" && reconnectAfterDown { status = "Connected" }
                return .init(succeeded: true, text: lastStatus)
            }
            #expect(executable == "/fixture/Tailscale")
            #expect(environment["TAILSCALE_BE_CLI"] == "1")
            commands.append(contentsOf: arguments)
            status = arguments == ["down"] ? "Disconnected" : "Connected"
            return .init(succeeded: true, text: "")
        }
    }
}

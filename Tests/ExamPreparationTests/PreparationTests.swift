import Foundation
import Testing
@testable import ExamPreparation

private let idea = AppEntry(id: 1, name: "IntelliJ IDEA", bundleIdentifier: "com.jetbrains.intellij")
private let zen = AppEntry(id: 2, name: "Zen", bundleIdentifier: "app.zen-browser.zen")
private let safari = AppEntry(id: 3, name: "Safari", bundleIdentifier: "com.apple.Safari")
private let mail = AppEntry(id: 4, name: "Mail", bundleIdentifier: "com.apple.mail")
private let code = AppEntry(id: 5, name: "Visual Studio Code", bundleIdentifier: "com.microsoft.VSCode")

@Test func closesTheOtherEditorBrowserAndAppsRunningAtActivation() {
    let exam = ExamApps(browser: installedApp(zen), editor: installedApp(code))
    #expect(exam.appsToClose(from: [idea, zen, safari, mail, code]).map(\.id) == [idea.id, safari.id, mail.id])

    let changed = ExamApps(browser: installedApp(safari), editor: installedApp(idea))
    #expect(changed.appsToClose(from: [idea, zen, safari, mail, code]).map(\.id) == [zen.id, mail.id, code.id])
}

@MainActor
@Test func opensSelectedAppsEvenWhenNeitherWasRunning() async {
    let exam = ExamApps(browser: installedApp(zen), editor: installedApp(code))
    let running = [mail, safari]
    var opened: [String] = []
    let failures = await exam.openRequired { app in
        opened.append(app.bundleIdentifier)
        return true
    }
    #expect(failures.isEmpty)
    #expect(opened == [code.bundleIdentifier, zen.bundleIdentifier])
    #expect(exam.appsToClose(from: running).map(\.id) == [mail.id, safari.id])
}

@MainActor
@Test func reportsWhichRequiredAppFailedToOpen() async {
    let exam = ExamApps(browser: installedApp(zen), editor: installedApp(idea))
    let failures = await exam.openRequired { $0.bundleIdentifier != idea.bundleIdentifier }
    #expect(failures == [idea.name])
}

private func installedApp(_ app: AppEntry) -> RestorableApp {
    RestorableApp(name: app.name, bundleIdentifier: app.bundleIdentifier,
                  bundleURL: URL(filePath: "/Applications/\(app.name).app"))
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

import Foundation

enum VPNState: String {
    case connected = "Verbunden"
    case disconnected = "Getrennt"
    case connecting = "Verbindet …"
    case disconnecting = "Trennt …"
    case unavailable = "Nicht gefunden"
    case unknown = "Status unklar"

    init(statusLine: String) {
        switch statusLine.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "Connected": self = .connected
        case "Disconnected": self = .disconnected
        case "Connecting": self = .connecting
        case "Disconnecting": self = .disconnecting
        default: self = .unknown
        }
    }
}

struct Tailscale: Sendable {
    struct Result: Sendable {
        let state: VPNState
        let message: String?
    }

    struct CommandOutput: Sendable {
        let succeeded: Bool
        let text: String
    }

    typealias Run = @Sendable (String, [String], [String: String]) -> CommandOutput

    private let executable: String?
    private let run: Run

    init(executable: String? = Tailscale.findExecutable(), run: @escaping Run = Tailscale.runProcess) {
        self.executable = executable
        self.run = run
    }

    func status() -> VPNState {
        guard executable != nil else { return .unavailable }
        let result = run("/usr/sbin/scutil", ["--nc", "status", "Tailscale"], [:])
        guard result.succeeded, let firstLine = result.text.split(whereSeparator: \.isNewline).first else {
            return .unknown
        }
        return VPNState(statusLine: String(firstLine))
    }

    func setConnected(_ connected: Bool) async -> Result {
        guard let executable else {
            return Result(state: .unavailable, message: "Tailscale wurde auf diesem Mac nicht gefunden.")
        }
        let requested: VPNState = connected ? .connected : .disconnected
        let before = status()
        guard before != requested else { return Result(state: before, message: nil) }
        guard before == (connected ? .disconnected : .connected) else {
            return Result(state: before, message: "Prüfe die Verbindung im Tailscale-Menü und versuche es erneut.")
        }

        let command = run(executable, [connected ? "up" : "down"], ["TAILSCALE_BE_CLI": "1"])
        guard command.succeeded else {
            return Result(state: status(), message: "Tailscale hat die Änderung nicht bestätigt. Prüfe das Tailscale-Menü.")
        }

        var observed = status()
        for _ in 0..<6 where observed != requested {
            try? await Task.sleep(for: .milliseconds(300))
            observed = status()
        }

        // Check again because VPN On Demand can reconnect after a successful disconnect.
        if observed == requested && !connected {
            try? await Task.sleep(for: .milliseconds(850))
            observed = status()
        }
        let message = observed == requested ? nil
            : "Der gewünschte Zustand ist nicht aktiv. Prüfe Tailscale und die Einstellung „Bei Bedarf verbinden“."
        return Result(state: observed, message: message)
    }

    static func findExecutable() -> String? {
        ["/Applications/Tailscale.app/Contents/MacOS/Tailscale", "/usr/local/bin/tailscale",
         "/opt/homebrew/bin/tailscale"].first(where: FileManager.default.isExecutableFile(atPath:))
    }

    static func runProcess(_ executable: String, _ arguments: [String],
                           _ environment: [String: String]) -> CommandOutput {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { _, value in value }
        process.standardOutput = output
        process.standardError = output

        do {
            try process.run()
        } catch {
            return CommandOutput(succeeded: false, text: "")
        }

        let timeout = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 5, execute: timeout)
        defer { timeout.cancel() }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return CommandOutput(succeeded: process.terminationStatus == 0, text: String(decoding: data, as: UTF8.self))
    }
}

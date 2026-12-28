import Foundation

struct RestorableApp: Codable, Equatable, Sendable {
    let name: String
    let bundleIdentifier: String
    let bundleURL: URL
}

struct ExamSession: Codable, Equatable {
    var apps: [RestorableApp]
    var reconnectTailscale: Bool
    /// True from the start of a restore until it is complete. The reopened apps must not count as "still open" then.
    var restoring: Bool? = nil

    @MainActor
    mutating func restoreApps(using reopen: (RestorableApp) async -> Bool) async {
        var failed: [RestorableApp] = []
        for app in apps where !(await reopen(app)) {
            failed.append(app)
        }
        apps = failed
    }

    /// Closes more apps during the session. It saves them before they quit, so a crash cannot lose them.
    /// `quit` returns the bundle identifiers of the apps that accepted the request.
    @MainActor
    mutating func close(_ more: [RestorableApp], save: (ExamSession) -> Bool, quit: () -> Set<String>) {
        let known = Set(apps.map(\.bundleIdentifier))
        let added = more.filter { !known.contains($0.bundleIdentifier) }
        var next = self
        next.apps += added
        guard save(next) else { return }

        let accepted = quit()
        let rejected = Set(added.map(\.bundleIdentifier)).subtracting(accepted)
        next.apps.removeAll { rejected.contains($0.bundleIdentifier) }
        self = next
        if !rejected.isEmpty { _ = save(next) }
    }

    var hasPendingChanges: Bool { reconnectTailscale || !apps.isEmpty }
}

struct SessionStore {
    let file: URL

    static let local = SessionStore(file: URL.applicationSupportDirectory
        .appending(path: "local.pruefungsvorbereitung.mac", directoryHint: .isDirectory)
        .appending(path: "exam-session.json", directoryHint: .notDirectory))

    func load() throws -> ExamSession? {
        do {
            return try JSONDecoder().decode(ExamSession.self, from: Data(contentsOf: file))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    func save(_ session: ExamSession?) throws {
        guard let session else {
            do {
                try FileManager.default.removeItem(at: file)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                return
            }
            return
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try JSONEncoder().encode(session).write(to: file, options: .atomic)
    }
}

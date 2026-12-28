import Foundation

struct RestorableApp: Codable, Equatable, Sendable {
    let name: String
    let bundleIdentifier: String
    let bundleURL: URL
}

struct ExamSession: Codable, Equatable {
    /// Earlier versions wrote no mode. Their sessions are exam sessions.
    var mode: LockInMode? = nil
    var apps: [RestorableApp]
    var reconnectTailscale: Bool

    @MainActor
    mutating func restoreApps(using reopen: (RestorableApp) async -> Bool) async {
        var failed: [RestorableApp] = []
        for app in apps where !(await reopen(app)) {
            failed.append(app)
        }
        apps = failed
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

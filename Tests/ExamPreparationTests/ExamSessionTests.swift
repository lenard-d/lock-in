import Foundation
import Testing
@testable import ExamPreparation

private let calculator = RestorableApp(name: "Calculator", bundleIdentifier: "com.apple.calculator",
                                      bundleURL: URL(fileURLWithPath: "/System/Applications/Calculator.app"))
private let notes = RestorableApp(name: "Notes", bundleIdentifier: "com.apple.Notes",
                                 bundleURL: URL(fileURLWithPath: "/System/Applications/Notes.app"))

@Test func sessionSurvivesRelaunchAndClearsAfterRestore() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let file = directory.appending(path: "session.json")
    let before = SessionStore(file: file)
    #expect(try before.load() == nil)
    let snapshot = ExamSession(apps: [calculator], reconnectTailscale: true)
    try before.save(snapshot)

    let after = SessionStore(file: file)
    #expect(try after.load() == snapshot)
    try after.save(nil)
    #expect(try before.load() == nil)
}

@Test func sessionKeepsItsModeAndReadsFilesOfEarlierVersions() throws {
    let study = ExamSession(mode: .study, apps: [notes], reconnectTailscale: false)
    #expect(try JSONDecoder().decode(ExamSession.self, from: JSONEncoder().encode(study)) == study)
    let earlier = Data(#"{"apps":[],"reconnectTailscale":true}"#.utf8)
    #expect(try JSONDecoder().decode(ExamSession.self, from: earlier).mode == nil)
}

@Test func emptyActiveSessionDiffersFromDisabledMode() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let store = SessionStore(file: directory.appending(path: "session.json"))
    let empty = ExamSession(apps: [], reconnectTailscale: false)
    try store.save(empty)
    #expect(try store.load() == empty)
    #expect(!empty.hasPendingChanges)
}

@Test @MainActor func partialRestoreOnlyRetriesFailedApp() async {
    var session = ExamSession(apps: [calculator, notes], reconnectTailscale: true)
    var attempts: [RestorableApp] = []
    await session.restoreApps { app in
        attempts.append(app)
        return app == calculator
    }
    #expect(attempts == [calculator, notes])
    #expect(session.apps == [notes])
    #expect(session.reconnectTailscale)

    attempts = []
    await session.restoreApps { app in
        attempts.append(app)
        return true
    }
    #expect(attempts == [notes])
    #expect(session.hasPendingChanges)
    session.reconnectTailscale = false
    #expect(!session.hasPendingChanges)
}

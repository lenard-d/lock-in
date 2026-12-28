import Foundation

enum ExamAppAction: String, CaseIterable, Codable {
    case open
    case keepOpen
    case close
}

/// Each mode keeps its own browser, IDE and app rules.
enum LockInMode: String, CaseIterable, Codable {
    case exam
    case study

    /// The exam keys are the names that earlier versions used, so saved choices stay.
    func storageKey(_ setting: String) -> String { rawValue + setting }
}

struct ExamAppRules: RawRepresentable {
    private struct Rule: Codable {
        let app: RestorableApp
        let action: ExamAppAction
    }

    private var rules: [String: Rule]

    init() {
        rules = [:]
    }

    /// Tailscale is a menu bar app. Without this visible rule, study mode would ask it to quit.
    init(initialFor mode: LockInMode, tailscale: RestorableApp?) {
        self.init()
        if mode == .study, let tailscale { setAction(.keepOpen, for: tailscale) }
    }

    init?(rawValue: String) {
        guard let decoded = try? JSONDecoder().decode([String: Rule].self, from: Data(rawValue.utf8)) else {
            return nil
        }
        rules = decoded
    }

    var rawValue: String {
        guard let data = try? JSONEncoder().encode(rules) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }

    var configuredApps: [RestorableApp] { rules.values.map(\.app) }

    var appsToOpen: [RestorableApp] {
        rules.sorted { $0.key < $1.key }.compactMap { _, rule in
            rule.action == .open ? rule.app : nil
        }
    }

    func action(for bundleIdentifier: String) -> ExamAppAction {
        rules[bundleIdentifier]?.action ?? .close
    }

    mutating func setAction(_ action: ExamAppAction, for app: RestorableApp) {
        rules[app.bundleIdentifier] = action == .close ? nil : Rule(app: app, action: action)
    }
}

struct ExamApps {
    let browser: RestorableApp?
    let editor: RestorableApp?
    var rules = ExamAppRules()
    var mode = LockInMode.exam

    var isReady: Bool { browser != nil && (editor != nil || mode == .study) }

    var requiredApps: [RestorableApp] { [browser, editor].compactMap { $0 } }

    func action(for bundleIdentifier: String) -> ExamAppAction {
        requiredApps.contains { $0.bundleIdentifier == bundleIdentifier }
            ? .open : rules.action(for: bundleIdentifier)
    }

    func appsToClose(from running: [AppEntry]) -> [AppEntry] {
        running.filter { action(for: $0.app.bundleIdentifier) == .close }
    }

    func overview(from running: [AppEntry]) -> [ExamAppRow] {
        let runningApps = running.map(\.app)
        let runningIDs = Set(runningApps.map(\.bundleIdentifier))
        var seen: Set<String> = []
        return (requiredApps + runningApps + rules.configuredApps).compactMap { app in
            let id = app.bundleIdentifier
            guard seen.insert(id).inserted else { return nil }
            let role: ExamAppRow.Role? = id == browser?.bundleIdentifier ? .browser
                : id == editor?.bundleIdentifier ? .editor : nil
            return ExamAppRow(app: app, action: action(for: id), role: role, isRunning: runningIDs.contains(id))
        }
    }

    @MainActor
    func openRequired(using open: (RestorableApp) async -> Bool) async -> [String] {
        let candidates = Array(requiredApps.reversed()) + rules.appsToOpen
        var seen: Set<String> = []
        var failures: [String] = []
        for app in candidates where seen.insert(app.bundleIdentifier).inserted {
            if !(await open(app)) { failures.append(app.name) }
        }
        return failures
    }
}

struct ExamAppRow: Identifiable {
    enum Role {
        case browser
        case editor
    }

    let app: RestorableApp
    let action: ExamAppAction
    let role: Role?
    let isRunning: Bool

    var id: String { app.bundleIdentifier }
    var hasRemovableRule: Bool { role == nil && action != .close }
}

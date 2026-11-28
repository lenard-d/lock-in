import AppKit

struct AppEntry: Identifiable {
    let id: pid_t
    let name: String
    let bundleIdentifier: String
}

struct ExamApps {
    let browser: RestorableApp
    let editor: RestorableApp

    func keepsOpen(_ app: AppEntry) -> Bool {
        app.bundleIdentifier == browser.bundleIdentifier || app.bundleIdentifier == editor.bundleIdentifier
    }

    func appsToClose(from running: [AppEntry]) -> [AppEntry] {
        running.filter { !keepsOpen($0) }
    }

    @MainActor
    func openRequired(using open: (RestorableApp) async -> Bool) async -> [String] {
        var failures: [String] = []
        for app in [editor, browser] where !(await open(app)) {
            failures.append(app.name)
        }
        return failures
    }
}

@MainActor
enum RunningApps {
    private static let supportedEditors = [
        ("com.microsoft.VSCode", "Visual Studio Code"),
        ("com.jetbrains.intellij", "IntelliJ IDEA"),
        ("com.jetbrains.intellij.ce", "IntelliJ IDEA Community Edition")
    ]

    private static let knownBrowsers: Set<String> = [
        "com.apple.Safari", "com.google.Chrome", "org.mozilla.firefox", "com.microsoft.edgemac",
        "com.brave.Browser", "com.vivaldi.Vivaldi", "company.thebrowser.Browser", "app.zen-browser.zen",
        "net.imput.helium", "com.operasoftware.Opera", "org.chromium.Chromium", "com.kagi.kagimacOS",
        "com.apple.SafariTechnologyPreview", "com.google.Chrome.beta", "com.google.Chrome.canary",
        "org.mozilla.firefoxdeveloperedition", "org.mozilla.nightly", "org.mozilla.nightlyunofficial",
        "com.duckduckgo.macos.browser", "com.google.chrome.for.testing"
    ]

    static func snapshot() -> [AppEntry] {
        NSWorkspace.shared.runningApplications.compactMap { app -> AppEntry? in
            guard let identifier = app.bundleIdentifier, let name = app.localizedName,
                  let url = app.bundleURL, !app.isTerminated,
                  app != NSRunningApplication.current, identifier != "com.apple.finder" else { return nil }
            let isMenuBarApp = app.activationPolicy == .accessory
                && !identifier.hasPrefix("com.apple.")
                && !url.path.contains("/Contents/")
            guard app.activationPolicy == .regular || isMenuBarApp else { return nil }
            return AppEntry(id: app.processIdentifier, name: name, bundleIdentifier: identifier)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func browsers() -> [RestorableApp] {
        let workspace = NSWorkspace.shared
        return knownBrowsers.compactMap { identifier -> RestorableApp? in
            guard let url = workspace.urlForApplication(withBundleIdentifier: identifier) else { return nil }
            let name = identifier == "org.mozilla.nightlyunofficial"
                ? "Firefox Nightly" : url.deletingPathExtension().lastPathComponent
            return RestorableApp(name: name, bundleIdentifier: identifier, bundleURL: url)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func editors() -> [RestorableApp] {
        supportedEditors.compactMap { identifier, name in
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return nil }
            return RestorableApp(name: name, bundleIdentifier: identifier, bundleURL: url)
        }
    }

    static func restorationRecords(for entries: [AppEntry]) -> [RestorableApp] {
        var seen = Set<String>()
        return entries.compactMap { entry in
            guard let url = matchingApp(entry)?.bundleURL,
                  seen.insert(entry.bundleIdentifier).inserted else { return nil }
            return RestorableApp(name: entry.name, bundleIdentifier: entry.bundleIdentifier, bundleURL: url)
        }
    }

    static func requestQuit(_ entries: [AppEntry]) -> Set<String> {
        Set(entries.compactMap { entry in
            matchingApp(entry)?.terminate() == true ? entry.bundleIdentifier : nil
        })
    }

    static func isRunning(_ entry: AppEntry) -> Bool {
        matchingApp(entry) != nil
    }

    static func isRunning(bundleIdentifier: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
            .contains(where: { !$0.isTerminated })
    }

    static func reopen(_ saved: RestorableApp) async -> Bool {
        if isRunning(bundleIdentifier: saved.bundleIdentifier) { return true }
        let workspace = NSWorkspace.shared
        let url = Bundle(url: saved.bundleURL)?.bundleIdentifier == saved.bundleIdentifier
            ? saved.bundleURL : workspace.urlForApplication(withBundleIdentifier: saved.bundleIdentifier)
        guard let url else { return false }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        do {
            let app = try await workspace.openApplication(at: url, configuration: configuration)
            return !app.isTerminated
        } catch {
            return false
        }
    }

    private static func matchingApp(_ entry: AppEntry) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: entry.id),
              app.bundleIdentifier == entry.bundleIdentifier, !app.isTerminated else { return nil }
        return app
    }
}

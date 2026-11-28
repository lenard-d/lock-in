import AppKit

struct AppEntry: Identifiable {
    let id: pid_t
    let app: RestorableApp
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
                  canConfigure(identifier) else { return nil }
            let isMenuBarApp = app.activationPolicy == .accessory
                && !identifier.hasPrefix("com.apple.")
                && !url.path.contains("/Contents/")
            guard app.activationPolicy == .regular || isMenuBarApp else { return nil }
            return AppEntry(id: app.processIdentifier,
                            app: RestorableApp(name: name, bundleIdentifier: identifier, bundleURL: url))
        }
        .sorted { $0.app.name.localizedStandardCompare($1.app.name) == .orderedAscending }
    }

    static func selectableApp(at url: URL) -> RestorableApp? {
        guard let bundle = Bundle(url: url),
              let identifier = bundle.bundleIdentifier, canConfigure(identifier),
              bundle.object(forInfoDictionaryKey: "CFBundlePackageType") as? String == "APPL" else { return nil }
        let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
            ?? url.deletingPathExtension().lastPathComponent
        return RestorableApp(name: name, bundleIdentifier: identifier, bundleURL: url)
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
            guard matchingApp(entry) != nil,
                  seen.insert(entry.app.bundleIdentifier).inserted else { return nil }
            return entry.app
        }
    }

    static func requestQuit(_ entries: [AppEntry]) -> Set<String> {
        Set(entries.compactMap { entry in
            matchingApp(entry)?.terminate() == true ? entry.app.bundleIdentifier : nil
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
              app.bundleIdentifier == entry.app.bundleIdentifier, !app.isTerminated else { return nil }
        return app
    }

    private static func canConfigure(_ identifier: String) -> Bool {
        identifier != "com.apple.finder" && identifier != Bundle.main.bundleIdentifier
    }
}

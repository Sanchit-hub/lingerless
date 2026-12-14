import AppKit

/// Reads what is running right now.
public enum Inspector {
    public static func snapshot(_ app: NSRunningApplication) -> ProcessSnapshot {
        let policy = ActivationPolicy(rawValue: app.activationPolicy.rawValue) ?? .prohibited
        let name = (app.localizedName ?? app.bundleURL?.deletingPathExtension().lastPathComponent ?? "pid \(app.processIdentifier)")
            .trimmingCharacters(in: CharacterSet(charactersIn: "\u{200E}\u{200F}").union(.whitespaces))
        return ProcessSnapshot(pid: app.processIdentifier, name: name.isEmpty ? "pid \(app.processIdentifier)" : name,
                               bundleID: app.bundleIdentifier, bundlePath: app.bundleURL?.path,
                               executablePath: app.executableURL?.path, policy: policy, launchDate: app.launchDate)
    }

    public static func runningSnapshots() -> [ProcessSnapshot] {
        NSWorkspace.shared.runningApplications
            .filter { !$0.isTerminated && $0.processIdentifier > 0 }
            .map(snapshot)
    }

    /// Full scan: running apps, classified and protected, with launchd sources attached.
    public static func scan(policy: ProtectionPolicy = ProtectionPolicy()) -> [AppEntry] {
        let snaps = runningSnapshots().filter { $0.pid != policy.ownPID }
        let appPaths = Set(snaps.compactMap { $0.parentAppPath ?? $0.bundlePath }
            .filter { $0.hasSuffix(".app") && !Classifier.systemPathPrefixes.contains(where: $0.hasPrefix) })
        let items = LaunchScanner.scan(directories: LaunchScanner.standardDirectories()) + LaunchScanner.embedded(in: appPaths)
        return policy.entries(from: snaps, launchItems: items, launchdJobsByPID: LaunchScanner.loadedJobsByPID())
            .map { e in
                var e = e
                if let folder = e.snapshot.supportFolderOwner { e.ownerName = appName(forBundleID: folder) ?? folder }
                return e
            }
            .sorted { ($0.category.sortIndex, $0.displayName.lowercased()) < ($1.category.sortIndex, $1.displayName.lowercased()) }
    }
}

extension Inspector {
    /// "ai.sarvam.Kivi" -> "Kivi", when an app with that bundle id is installed.
    static func appName(forBundleID id: String) -> String? {
        guard id.contains("."), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

extension AppCategory {
    public var sortIndex: Int {
        switch self {
        case .menuBar: return 0
        case .helper: return 1
        case .visible: return 2
        case .system: return 3
        }
    }
}

import Foundation

/// The rules that stop Lingerless from quitting something it should not.
///
/// Two separate lists:
/// - the *protected list* is built in. Lingerless never quits these, not even one by one.
/// - the *keep list* is the user's. Those apps are skipped by "quit all background apps",
///   but can still be quit one at a time.
public struct ProtectionPolicy: Sendable {
    /// Processes macOS needs to keep the desktop alive.
    public static let coreBundleIDs: Set<String> = [
        "com.apple.finder",
        "com.apple.dock",
        "com.apple.loginwindow",
        "com.apple.WindowServer",
        "com.apple.systemuiserver",
        "com.apple.controlcenter",
        "com.apple.notificationcenterui",
        "com.apple.Spotlight",
        "com.apple.SecurityAgent",
        "com.apple.coreservices.uiagent",
        "com.apple.WindowManager",
    ]

    public static let coreNames: Set<String> = [
        "windowserver", "loginwindow", "launchd", "kernel_task", "finder", "dock", "systemuiserver",
    ]

    /// Bundle id prefixes of endpoint security, antivirus and device-management agents.
    /// Quitting these can break company compliance or leave the Mac unprotected.
    public static let securityPrefixes: [String] = [
        "com.crowdstrike.",
        "com.sentinelone.",
        "com.paloaltonetworks.",
        "com.microsoft.wdav",
        "com.microsoft.dlp",
        "com.jamf.",
        "com.jamfsoftware.",
        "io.kandji.",
        "com.kandji.",
        "com.objective-see.",
        "com.malwarebytes.",
        "com.sophos.",
        "com.eset.",
        "com.bitdefender.",
        "com.carbonblack.",
        "com.vmware.carbonblack",
        "com.trendmicro.",
        "com.mcafee.",
        "com.symantec.",
        "com.norton.",
        "com.avast.",
        "com.kaspersky.",
        "com.tenable.",
        "com.cisco.secureclient",
        "com.cisco.anyconnect",
        "com.zscaler.",
        "com.netskope.",
        "com.1password.",
        "com.agilebits.",
        "com.bitwarden.",
    ]

    /// The menu-bar app's bundle id; the CLI never quits it either.
    public static let lingerlessBundleID = "dev.lingerless.app"

    public var ownPID: Int32
    public var ownBundleID: String?

    public init(ownPID: Int32 = ProcessInfo.processInfo.processIdentifier, ownBundleID: String? = Bundle.main.bundleIdentifier) {
        self.ownPID = ownPID
        self.ownBundleID = ownBundleID
    }

    /// Why this entry must not be quit, or nil if it is fine to quit.
    /// - Parameter running: every process currently running, used to protect helpers of running apps.
    public func protectionReason(for s: ProcessSnapshot, category: AppCategory, running: [ProcessSnapshot]) -> String? {
        if s.pid == ownPID || (ownBundleID != nil && s.bundleID == ownBundleID) || s.bundleID == Self.lingerlessBundleID {
            return "This is Lingerless itself"
        }
        if s.pid <= 1 { return "Core system process" }
        if let id = s.bundleID, Self.coreBundleIDs.contains(id) {
            return "macOS needs this to run the desktop"
        }
        if Self.coreNames.contains(s.name.lowercased()) {
            return "macOS needs this to run the desktop"
        }
        if let id = s.bundleID?.lowercased(),
           Self.securityPrefixes.contains(where: { id.hasPrefix($0.lowercased()) }) {
            return "Security or device-management software"
        }
        if category == .system { return "Part of macOS" }
        if category == .helper, let parent = s.parentAppPath,
           let owner = running.first(where: { $0.pid != s.pid && $0.bundlePath == parent }) {
            return "Part of \(owner.name). Quit \(owner.name) instead"
        }
        return nil
    }

    /// Build full entries from raw snapshots: classify, protect and attach launch sources.
    public func entries(from snapshots: [ProcessSnapshot], launchItems: [LaunchItem] = [],
                        launchdJobsByPID: [Int32: String] = [:]) -> [AppEntry] {
        snapshots.map { s in
            let category = Classifier.classify(s)
            var sources = LaunchItem.matching(s, in: launchItems)
            if let label = launchdJobsByPID[s.pid], !sources.contains(where: { $0.item.label == label }) {
                let known = launchItems.first { $0.label == label }
                    ?? LaunchItem(label: label, domain: .loadedJob, keepAlive: false)
                sources.append(LaunchSource(item: known, relation: .launchesThisApp))
            }
            return AppEntry(snapshot: s, category: category,
                            protectionReason: protectionReason(for: s, category: category, running: snapshots),
                            launchSources: sources)
        }
    }
}

/// Picks what "quit all background apps" should close.
public enum BatchSelector {
    /// - Parameters:
    ///   - categories: which groups to include. By default only menu-bar apps, plus helpers whose
    ///     parent app is no longer running (protected helpers are skipped anyway).
    ///   - keepList: bundle ids or names (case-insensitive) the user wants left alone.
    public static func targets(from entries: [AppEntry],
                               categories: Set<AppCategory> = [.menuBar, .helper],
                               keepList: [String]) -> [AppEntry] {
        let keep = Set(keepList.map { $0.lowercased() })
        return entries.filter { e in
            guard categories.contains(e.category) else { return false }
            guard !e.isProtected, skipReason(e.snapshot) == nil else { return false }
            return !KeepList.matches(e.snapshot, keep: keep)
        }
    }

    /// Apps "quit all" leaves alone even though you may quit them one by one.
    /// Updaters are skipped: stopping one in the middle of installing can leave an app half-updated.
    public static func skipReason(_ s: ProcessSnapshot) -> String? {
        let id = (s.bundleID ?? "").lowercased()
        let name = s.name.lowercased()
        if id.contains("sparkle") || id.contains("update") || id.contains("keystone")
            || name.contains("updater") || name.contains("autoupdate") {
            return "Updater: skipped by Quit all so an update isn't cut off"
        }
        return nil
    }
}

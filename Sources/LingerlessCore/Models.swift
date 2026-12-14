import Foundation

/// Mirror of `NSApplication.ActivationPolicy`, kept separate so the core logic stays testable
/// without AppKit objects.
public enum ActivationPolicy: Int, Codable, Sendable {
    /// Has a Dock icon and a menu bar. These are the apps the Force Quit window shows.
    case regular = 0
    /// `LSUIElement` apps: no Dock icon, usually a menu-bar icon (Cloudflare WARP, most tray apps).
    case accessory = 1
    /// `LSBackgroundOnly` apps, widgets, XPC services: no UI of their own.
    case prohibited = 2
}

/// Where a running process belongs in Lingerless's list.
public enum AppCategory: String, Codable, Sendable, CaseIterable {
    /// Regular apps with a Dock icon. Force Quit already shows these.
    case visible
    /// Accessory (`LSUIElement`) apps that are not inside another app: usually menu-bar apps.
    case menuBar
    /// Background-only apps and helpers nested inside another app bundle.
    case helper
    /// Anything shipped by macOS itself. Hidden by default and never quit.
    case system

    public var title: String {
        switch self {
        case .visible: return "Visible apps"
        case .menuBar: return "Menu-bar apps"
        case .helper: return "Background helpers"
        case .system: return "System processes"
        }
    }
}

/// A plain-data snapshot of one running process, taken from `NSRunningApplication`.
public struct ProcessSnapshot: Codable, Hashable, Sendable {
    public var pid: Int32
    public var name: String
    public var bundleID: String?
    public var bundlePath: String?
    public var executablePath: String?
    public var policy: ActivationPolicy
    public var launchDate: Date?

    public init(pid: Int32, name: String, bundleID: String? = nil, bundlePath: String? = nil,
                executablePath: String? = nil, policy: ActivationPolicy, launchDate: Date? = nil) {
        self.pid = pid
        self.name = name
        self.bundleID = bundleID
        self.bundlePath = bundlePath
        self.executablePath = executablePath
        self.policy = policy
        self.launchDate = launchDate
    }

    /// The outermost `.app` that contains this process, if the process is nested inside one
    /// (for example `/Applications/Google Chrome.app` for a Chrome helper).
    public var parentAppPath: String? {
        guard let path = bundlePath ?? executablePath else { return nil }
        return ProcessSnapshot.outerAppPath(containing: path, excludingSelf: true)
    }

    /// For apps that live outside /Applications in another app's private folder, such as Sparkle's
    /// `~/Library/Caches/<bundle id>/org.sparkle-project.Sparkle/.../Updater.app`, the owning folder name.
    public var supportFolderOwner: String? {
        guard let path = bundlePath ?? executablePath else { return nil }
        for marker in ["/Library/Caches/", "/Library/Application Support/", "/Library/Containers/"] {
            guard let r = path.range(of: marker) else { continue }
            let rest = path[r.upperBound...]
            guard let folder = rest.split(separator: "/").first, rest.contains("/") else { continue }
            return String(folder)
        }
        return nil
    }

    static func outerAppPath(containing path: String, excludingSelf: Bool) -> String? {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        for (index, part) in parts.enumerated() where part.hasSuffix(".app") {
            let prefix = parts[0...index].joined(separator: "/")
            if excludingSelf && prefix == path { return nil }
            return prefix
        }
        return nil
    }
}

/// A snapshot plus everything Lingerless worked out about it.
public struct AppEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: Int32 { snapshot.pid }
    public var snapshot: ProcessSnapshot
    public var category: AppCategory
    /// Non-nil when Lingerless refuses to quit this process, with the reason in plain words.
    public var protectionReason: String?
    /// launchd jobs, login items or embedded agents that can start this app again.
    public var launchSources: [LaunchSource]
    /// Readable name of the app this one works for, when it lives in that app's private folder.
    public var ownerName: String?

    public init(snapshot: ProcessSnapshot, category: AppCategory, protectionReason: String? = nil,
                launchSources: [LaunchSource] = []) {
        self.snapshot = snapshot
        self.category = category
        self.protectionReason = protectionReason
        self.launchSources = launchSources
    }

    public var isProtected: Bool { protectionReason != nil }

    /// True when at least one launch source is set to restart the app after it exits.
    public var relaunchesItself: Bool { launchSources.contains { $0.restartsApp } }

    /// Name shown in lists; helpers get their parent app's name added.
    public var displayName: String {
        var name = baseDisplayName
        if let owner = ownerName ?? snapshot.supportFolderOwner, !name.localizedCaseInsensitiveContains(owner) {
            name += " (\(owner))"
        }
        return name
    }

    private var baseDisplayName: String {
        // Helpers often share the parent's localized name; the bundle file name is more specific.
        if category == .helper, let path = snapshot.bundlePath, path.hasSuffix(".app") {
            let file = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            if file.count > snapshot.name.count && file.localizedCaseInsensitiveContains(snapshot.name) {
                return file
            }
        }
        if category == .helper, let path = snapshot.bundlePath, path.hasSuffix(".appex") {
            if snapshot.name.lowercased().hasSuffix("extension") { return snapshot.name }
            return "\(snapshot.name) extension"
        }
        if category == .helper, let parent = snapshot.parentAppPath {
            let parentName = (parent as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")
            if !snapshot.name.localizedCaseInsensitiveContains(parentName) {
                return "\(snapshot.name) (\(parentName))"
            }
        }
        return snapshot.name
    }
}

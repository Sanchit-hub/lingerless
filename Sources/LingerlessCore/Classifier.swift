import Foundation

/// Decides which group a process belongs to. Pure logic: no AppKit, no disk access.
public enum Classifier {
    /// Path prefixes that only macOS itself installs into.
    static let systemPathPrefixes = [
        "/System/",
        "/usr/",
        "/sbin/",
        "/bin/",
        "/Library/Apple/",
        "/private/var/db/",
    ]

    public static func isSystem(_ s: ProcessSnapshot) -> Bool {
        let paths = [s.bundlePath, s.executablePath].compactMap { $0 }
        if paths.contains(where: { path in systemPathPrefixes.contains { path.hasPrefix($0) } }) {
            return true
        }
        // A process with no path at all and an Apple bundle id is a system process.
        if paths.isEmpty, let id = s.bundleID, id.hasPrefix("com.apple.") { return true }
        return false
    }

    /// Bundle types that never stand on their own as user apps.
    static let helperExtensions = [".appex", ".xpc", ".bundle", ".framework"]

    public static func classify(_ s: ProcessSnapshot) -> AppCategory {
        // Regular apps are what Force Quit already shows; keep them together, Apple or not.
        if s.policy == .regular {
            return isSystem(s) ? .system : .visible
        }
        if isSystem(s) { return .system }

        let path = s.bundlePath ?? s.executablePath ?? ""
        let nested = s.parentAppPath != nil
        let helperType = helperExtensions.contains { path.hasSuffix($0) }
        if nested || helperType { return .helper }

        switch s.policy {
        case .accessory: return .menuBar
        case .prohibited, .regular: return .helper
        }
    }
}

import Foundation

/// One launchd job (LaunchAgent, LaunchDaemon, or an agent embedded in an app bundle).
public struct LaunchItem: Codable, Hashable, Sendable {
    public enum Domain: String, Codable, Sendable {
        /// `~/Library/LaunchAgents`: the user can turn these off without a password.
        case userAgent
        /// `/Library/LaunchAgents`: runs for every user, needs admin to change.
        case globalAgent
        /// `/Library/LaunchDaemons`: runs as root, needs admin to change.
        case daemon
        /// Inside the app bundle (`Contents/Library/LaunchAgents` or `LoginItems`), registered with
        /// `SMAppService`. Turned off in System Settings > General > Login Items.
        case embedded
        /// Found only in `launchctl list` (no plist file seen).
        case loadedJob

        public var title: String {
            switch self {
            case .userAgent: return "User LaunchAgent"
            case .globalAgent: return "LaunchAgent (all users)"
            case .daemon: return "LaunchDaemon (root)"
            case .embedded: return "Login item inside the app"
            case .loadedJob: return "launchd job"
            }
        }
    }

    public var label: String
    public var plistPath: String?
    public var program: String?
    public var domain: Domain
    public var keepAlive: Bool
    public var runAtLoad: Bool
    public var associatedBundleIDs: [String]

    public init(label: String, plistPath: String? = nil, program: String? = nil, domain: Domain,
                keepAlive: Bool, runAtLoad: Bool = false, associatedBundleIDs: [String] = []) {
        self.label = label
        self.plistPath = plistPath
        self.program = program
        self.domain = domain
        self.keepAlive = keepAlive
        self.runAtLoad = runAtLoad
        self.associatedBundleIDs = associatedBundleIDs
    }

    /// Parse a launchd plist dictionary. Returns nil if it has no `Label`.
    public static func parse(_ dict: [String: Any], plistPath: String?, domain: Domain) -> LaunchItem? {
        guard let label = dict["Label"] as? String else { return nil }
        let program = (dict["Program"] as? String) ?? (dict["ProgramArguments"] as? [String])?.first
        // KeepAlive can be a Bool or a dictionary of conditions; a dictionary still means
        // "launchd may restart this", so count it as true.
        let keepAlive: Bool
        switch dict["KeepAlive"] {
        case let b as Bool: keepAlive = b
        case is [String: Any]: keepAlive = true
        default: keepAlive = false
        }
        return LaunchItem(label: label, plistPath: plistPath, program: program, domain: domain,
                          keepAlive: keepAlive, runAtLoad: (dict["RunAtLoad"] as? Bool) ?? false,
                          associatedBundleIDs: (dict["AssociatedBundleIdentifiers"] as? [String]) ?? [])
    }

    /// How this job relates to a process.
    public enum Relation: String, Codable, Sendable {
        /// The job starts this very process; with KeepAlive it comes back after you quit it.
        case launchesThisApp
        /// The job runs another program shipped with the same app (a daemon, an updater).
        case companion
    }

    public func relation(to s: ProcessSnapshot) -> Relation? {
        let appPath = s.parentAppPath ?? s.bundlePath
        if let program {
            if let exe = s.executablePath, program == exe { return .launchesThisApp }
            if let bundle = s.bundlePath, program.hasPrefix(bundle + "/Contents/MacOS/") { return .launchesThisApp }
            if let appPath, program.hasPrefix(appPath + "/") { return .companion }
        }
        if let id = s.bundleID {
            if label == id { return .launchesThisApp }
            if associatedBundleIDs.contains(id) { return .companion }
            if label.hasPrefix(id + ".") { return .companion }
        }
        return nil
    }

    public static func matching(_ s: ProcessSnapshot, in items: [LaunchItem]) -> [LaunchSource] {
        items.compactMap { item in item.relation(to: s).map { LaunchSource(item: item, relation: $0) } }
    }

    /// Parse `launchctl list` output into pid → label, skipping ordinary app launches
    /// (labels starting with `application.`), which launchd does not restart.
    public static func parseLaunchctlList(_ output: String) -> [Int32: String] {
        var result: [Int32: String] = [:]
        for line in output.split(separator: "\n") {
            let cols = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard cols.count >= 3, let pid = Int32(cols[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let label = String(cols[2]).trimmingCharacters(in: .whitespaces)
            if label.hasPrefix("application.") { continue }
            result[pid] = label
        }
        return result
    }
}

public struct LaunchSource: Codable, Hashable, Sendable {
    public var item: LaunchItem
    public var relation: LaunchItem.Relation

    public init(item: LaunchItem, relation: LaunchItem.Relation) {
        self.item = item
        self.relation = relation
    }

    /// True when launchd will start this same app again after it is quit.
    public var restartsApp: Bool { relation == .launchesThisApp && (item.keepAlive || item.domain == .loadedJob) }
}

/// Reads launchd plists from disk.
public enum LaunchScanner {
    public static func standardDirectories(home: String = NSHomeDirectory()) -> [(String, LaunchItem.Domain)] {
        [
            (home + "/Library/LaunchAgents", .userAgent),
            ("/Library/LaunchAgents", .globalAgent),
            ("/Library/LaunchDaemons", .daemon),
        ]
    }

    public static func scan(directories: [(String, LaunchItem.Domain)]) -> [LaunchItem] {
        var items: [LaunchItem] = []
        let fm = FileManager.default
        for (dir, domain) in directories {
            guard let names = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for name in names where name.hasSuffix(".plist") {
                let path = dir + "/" + name
                guard let dict = NSDictionary(contentsOfFile: path) as? [String: Any],
                      let item = LaunchItem.parse(dict, plistPath: path, domain: domain) else { continue }
                items.append(item)
            }
        }
        return items
    }

    /// Agents and login-item helpers shipped inside each app bundle.
    public static func embedded(in appPaths: Set<String>) -> [LaunchItem] {
        var items: [LaunchItem] = []
        let fm = FileManager.default
        for app in appPaths {
            items += scan(directories: [
                (app + "/Contents/Library/LaunchAgents", .embedded),
                (app + "/Contents/Library/LaunchDaemons", .embedded),
            ])
            let loginDir = app + "/Contents/Library/LoginItems"
            for helper in (try? fm.contentsOfDirectory(atPath: loginDir)) ?? [] where helper.hasSuffix(".app") {
                let helperPath = loginDir + "/" + helper
                let id = Bundle(path: helperPath)?.bundleIdentifier ?? helper
                items.append(LaunchItem(label: id, plistPath: nil, program: helperPath + "/Contents/MacOS/",
                                        domain: .embedded, keepAlive: false, runAtLoad: true))
            }
        }
        return items
    }

    public static func loadedJobsByPID() -> [Int32: String] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        p.arguments = ["list"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [:] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return LaunchItem.parseLaunchctlList(String(decoding: data, as: UTF8.self))
    }
}

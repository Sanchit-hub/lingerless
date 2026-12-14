import AppKit

public enum QuitOutcome: Equatable, Sendable {
    /// The process exited and did not come back during the watch window.
    case quit
    /// The process exited, then the same app started again (launchd KeepAlive, a watchdog helper...).
    case relaunched(newPID: Int32)
    /// Still running after the timeout. Offer force quit.
    case stillRunning
    /// Lingerless refused: protected process.
    case refused(String)
    /// The app could not be asked to quit (already gone, or the request failed).
    case failed(String)

    public var summary: String {
        switch self {
        case .quit: return "quit"
        case .relaunched(let pid): return "came back by itself (new pid \(pid))"
        case .stillRunning: return "hasn't quit yet: it may be asking you to save, or still closing. Check it before you force quit"
        case .refused(let why): return "not quit: \(why)"
        case .failed(let why): return "failed: \(why)"
        }
    }
}

public enum Quitter {
    /// True while a process with this pid exists. Works without a run loop, unlike
    /// `NSRunningApplication.isTerminated`, which only updates when the main run loop spins.
    public static func isAlive(_ pid: Int32) -> Bool {
        if kill(pid, 0) == 0 { return true }
        return errno == EPERM
    }

    /// Quit gracefully (the same "Quit" Apple Event the app's own Quit menu sends),
    /// or force quit when `force` is true. Then watch for the app coming back.
    public static func quit(_ entry: AppEntry, force: Bool = false, timeout: TimeInterval = 5,
                            watch: TimeInterval = 3) -> QuitOutcome {
        if let why = entry.protectionReason { return .refused(why) }
        let pid = entry.snapshot.pid
        guard let app = NSRunningApplication(processIdentifier: pid) else {
            return isAlive(pid) ? .failed("not an app macOS can ask to quit") : .quit
        }
        let asked = force ? app.forceTerminate() : app.terminate()
        if !asked {
            if !isAlive(pid) { return .quit }
            // Background-only apps without a UI can't take the Quit event; SIGTERM is their normal
            // shutdown signal. Apps with a Dock icon never get it: they could lose unsaved work.
            if !force {
                if entry.snapshot.policy == .regular { return .failed("the app did not accept the Quit request") }
                if kill(pid, SIGTERM) != 0 { return .failed("macOS refused the quit request") }
            }
            if force, kill(pid, SIGKILL) != 0 { return .failed("macOS refused the force-quit request") }
        }
        let deadline = Date().addingTimeInterval(timeout)
        while isAlive(pid) && Date() < deadline { usleep(100_000) }
        if isAlive(pid) { return .stillRunning }

        guard watch > 0, let id = entry.snapshot.bundleID else { return .quit }
        let watchEnd = Date().addingTimeInterval(watch)
        while Date() < watchEnd {
            if let back = NSRunningApplication.runningApplications(withBundleIdentifier: id)
                .first(where: { $0.processIdentifier != pid && !$0.isTerminated }) {
                return .relaunched(newPID: back.processIdentifier)
            }
            usleep(200_000)
        }
        return .quit
    }
}

/// Turning off what relaunches an app. Lingerless only changes the user's own launchd domain;
/// for anything that needs admin rights it returns the command for the user to run.
public enum RelaunchControl {
    public struct Plan: Sendable {
        public var commands: [[String]]
        public var undo: [String]
        public var needsAdmin: Bool
        public var note: String
    }

    public static func plan(for item: LaunchItem, uid: uid_t = getuid()) -> Plan {
        switch item.domain {
        case .userAgent, .loadedJob:
            let target = "gui/\(uid)/\(item.label)"
            var cmds = [["/bin/launchctl", "disable", target]]
            if let path = item.plistPath {
                cmds.append(["/bin/launchctl", "bootout", "gui/\(uid)", path])
            } else {
                cmds.append(["/bin/launchctl", "bootout", target])
            }
            let undo = ["launchctl enable \(target)"] +
                (item.plistPath.map { ["launchctl bootstrap gui/\(uid) '\($0)'"] } ?? [])
            return Plan(commands: cmds, undo: undo, needsAdmin: false,
                        note: "Turns off \(item.label) for your user. Nothing is deleted.")
        case .globalAgent, .daemon:
            let domain = item.domain == .daemon ? "system" : "gui/\(uid)"
            let path = item.plistPath ?? "<plist>"
            return Plan(commands: [["sudo", "launchctl", "disable", "\(domain)/\(item.label)"],
                                   ["sudo", "launchctl", "bootout", domain, path]],
                        undo: ["sudo launchctl enable \(domain)/\(item.label)", "sudo launchctl bootstrap \(domain) '\(path)'"],
                        needsAdmin: true,
                        note: "Installed for all users; needs your admin password. Lingerless will not run sudo for you.")
        case .embedded:
            return Plan(commands: [], undo: [], needsAdmin: false,
                        note: "Registered by the app itself. Turn it off in System Settings > General > Login Items & Extensions.")
        }
    }

    /// Runs a non-admin plan. Returns the combined output.
    public static func apply(_ plan: Plan) -> (ok: Bool, output: String) {
        guard !plan.needsAdmin, !plan.commands.isEmpty else { return (false, plan.note) }
        var out = ""
        var ok = true
        for cmd in plan.commands {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: cmd[0])
            p.arguments = Array(cmd.dropFirst())
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = pipe
            do { try p.run() } catch { return (false, "\(error)") }
            p.waitUntilExit()
            out += String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            // bootout of an already-unloaded job fails harmlessly; only `disable` must succeed.
            if p.terminationStatus != 0 && cmd.contains("disable") { ok = false }
        }
        return (ok, out)
    }

    public static let loginItemsSettingsURL = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!
}

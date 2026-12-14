import Foundation
import LingerlessCore

let usage = """
lingerless: list and quit the apps Force Quit does not show.

USAGE
  lingerless list [--all] [--json]          Menu-bar apps and background helpers (--all adds visible + system)
  lingerless quit <app>... [--force]        Quit by name, bundle id or pid (graceful first)
  lingerless quit-background [--except a,b] [--include-helpers] [--force] [--dry-run] [--yes]
                                            Quit every menu-bar app except the keep list
  lingerless why <app>                      What starts this app, and whether it relaunches itself
  lingerless disable-relaunch <app> [--apply]
                                            Show (or, for your own LaunchAgents, run) the commands that stop it coming back
  lingerless keep [add|remove] [<app>]      Show or edit the keep list
"""

var args = Array(CommandLine.arguments.dropFirst())
func flag(_ name: String) -> Bool {
    if let i = args.firstIndex(of: name) { args.remove(at: i); return true }
    return false
}
func option(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    let v = args[i + 1]
    args.removeSubrange(i...(i + 1))
    return v
}
func fail(_ msg: String) -> Never {
    FileHandle.standardError.write((msg + "\n").data(using: .utf8)!)
    exit(1)
}

func badges(_ e: AppEntry) -> String {
    var b: [String] = []
    if e.relaunchesItself { b.append("↻ relaunches") }
    if let why = e.protectionReason { b.append("🔒 \(why)") }
    return b.isEmpty ? "" : "  [" + b.joined(separator: "; ") + "]"
}

/// Find one entry by pid, exact bundle id, exact name, then unique partial name.
func resolve(_ query: String, in entries: [AppEntry]) -> AppEntry {
    if let pid = Int32(query), let e = entries.first(where: { $0.snapshot.pid == pid }) { return e }
    let q = query.lowercased()
    let exact = entries.filter { $0.snapshot.bundleID?.lowercased() == q || $0.snapshot.name.lowercased() == q }
    if let e = preferNonHelper(exact) { return e }
    let partial = entries.filter { $0.displayName.lowercased().contains(q) || ($0.snapshot.bundleID?.lowercased().contains(q) ?? false) }
    if partial.isEmpty { fail("No running app matches \"\(query)\". Try `lingerless list --all`.") }
    if let e = preferNonHelper(partial) { return e }
    let names = partial.map { "  \($0.snapshot.pid)\t\($0.displayName)\t\($0.snapshot.bundleID ?? "")" }.joined(separator: "\n")
    fail("\"\(query)\" matches several apps; use a pid or bundle id:\n\(names)")
}

func preferNonHelper(_ list: [AppEntry]) -> AppEntry? {
    if list.count == 1 { return list[0] }
    let top = list.filter { $0.category == .menuBar || $0.category == .visible }
    return top.count == 1 ? top[0] : nil
}

func report(_ e: AppEntry, _ outcome: QuitOutcome) {
    print("\(e.displayName) (pid \(e.snapshot.pid)): \(outcome.summary)")
    if case .relaunched = outcome {
        print("  Run `lingerless why \(e.snapshot.bundleID ?? e.snapshot.name)` to see what restarts it.")
    }
}

guard let command = args.first else { print(usage); exit(0) }
args.removeFirst()
let keepList = KeepList()

switch command {
case "list", "ls":
    let all = flag("--all")
    let json = flag("--json")
    let entries = Inspector.scan().filter { all || $0.category == .menuBar || $0.category == .helper }
    if json {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        print(String(decoding: try! enc.encode(entries), as: UTF8.self))
        break
    }
    let keep = Set(keepList.load().map { $0.lowercased() })
    for cat in [AppCategory.menuBar, .helper, .visible, .system] {
        let group = entries.filter { $0.category == cat }
        guard !group.isEmpty else { continue }
        print("\n\(cat.title) (\(group.count))")
        for e in group {
            let kept = KeepList.matches(e.snapshot, keep: keep) ? "  [kept]" : ""
            print(String(format: "  %6d  %@", e.snapshot.pid, e.displayName) + "  " + (e.snapshot.bundleID ?? "") + kept + badges(e))
        }
    }
    if !all { print("\nSystem processes and Dock apps hidden. Add --all to see them.") }

case "quit":
    let force = flag("--force")
    guard !args.isEmpty else { fail("Name an app to quit.") }
    let entries = Inspector.scan()
    var failed = false
    for q in args {
        let e = resolve(q, in: entries)
        let outcome = Quitter.quit(e, force: force)
        report(e, outcome)
        if outcome == .stillRunning { print("  Run again with --force to force quit."); failed = true }
        if case .refused = outcome { failed = true }
        if case .failed = outcome { failed = true }
    }
    exit(failed ? 1 : 0)

case "quit-background":
    let force = flag("--force"), dry = flag("--dry-run"), yes = flag("--yes")
    let cats: Set<AppCategory> = flag("--include-helpers") ? [.menuBar, .helper] : [.menuBar]
    let extra = option("--except")?.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) } ?? []
    let targets = BatchSelector.targets(from: Inspector.scan(), categories: cats, keepList: keepList.load() + extra)
    if targets.isEmpty { print("Nothing to quit."); break }
    print("Will quit:")
    targets.forEach { print("  \($0.snapshot.pid)  \($0.displayName)") }
    let skipped = Inspector.scan().filter { cats.contains($0.category) && !$0.isProtected && BatchSelector.skipReason($0.snapshot) != nil }
    if !skipped.isEmpty { print("Skipping updaters: " + skipped.map(\.displayName).joined(separator: ", ")) }
    if dry { break }
    if !yes {
        print("Continue? [y/N] ", terminator: "")
        guard readLine()?.lowercased().hasPrefix("y") == true else { print("Cancelled."); break }
    }
    for e in targets { report(e, Quitter.quit(e, force: force, watch: 2)) }

case "why":
    guard let q = args.first else { fail("Name an app.") }
    let e = resolve(q, in: Inspector.scan())
    print("\(e.displayName)  pid \(e.snapshot.pid)  \(e.snapshot.bundleID ?? "")")
    print("Group: \(e.category.title)")
    if let p = e.snapshot.bundlePath { print("Path: \(p)") }
    if let why = e.protectionReason { print("Protected: \(why)") }
    if e.launchSources.isEmpty {
        print("No LaunchAgent or LaunchDaemon found for it. If it starts at login, it is probably a")
        print("login item: System Settings > General > Login Items & Extensions.")
    }
    for s in e.launchSources {
        let rel = s.relation == .launchesThisApp ? "starts this app" : "runs a companion program from the same app"
        print("• \(s.item.domain.title): \(s.item.label) — \(rel)")
        if s.restartsApp { print("    KeepAlive: launchd restarts it after you quit it") }
        if let path = s.item.plistPath { print("    \(path)") }
        if let prog = s.item.program { print("    runs \(prog)") }
    }

case "disable-relaunch":
    let apply = flag("--apply")
    guard let q = args.first else { fail("Name an app.") }
    let e = resolve(q, in: Inspector.scan())
    let sources = e.launchSources.filter { $0.relation == .launchesThisApp }
    if sources.isEmpty {
        print("Nothing in launchd starts \(e.displayName) directly. If it opens at login, turn it off in")
        print("System Settings > General > Login Items & Extensions.")
        break
    }
    for s in sources {
        let plan = RelaunchControl.plan(for: s.item)
        print("\(s.item.label): \(plan.note)")
        for c in plan.commands { print("  " + c.joined(separator: " ")) }
        if !plan.undo.isEmpty { print("  Undo: " + plan.undo.joined(separator: " && ")) }
        if apply && !plan.needsAdmin && !plan.commands.isEmpty {
            let r = RelaunchControl.apply(plan)
            print(r.ok ? "  Done." : "  Failed: \(r.output)")
        }
    }
    if !apply { print("Nothing changed. Add --apply to run the commands that do not need admin.") }

case "keep":
    let sub = args.first ?? "list"
    let item = args.dropFirst().joined(separator: " ")
    switch sub {
    case "add": guard !item.isEmpty else { fail("keep add <bundle id or name>") }; try keepList.add(item)
    case "remove", "rm": guard !item.isEmpty else { fail("keep remove <bundle id or name>") }; try keepList.remove(item)
    case "list": break
    default: fail("keep [add|remove] <bundle id or name>")
    }
    let items = keepList.load()
    print(items.isEmpty ? "Keep list is empty." : "Keep list:\n" + items.map { "  " + $0 }.joined(separator: "\n"))

case "help", "-h", "--help":
    print(usage)

default:
    fail("Unknown command \"\(command)\".\n\n" + usage)
}

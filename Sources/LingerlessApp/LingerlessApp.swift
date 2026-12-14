import SwiftUI
import AppKit
import ServiceManagement
import LingerlessCore

@MainActor
final class Model: ObservableObject {
    @Published var entries: [AppEntry] = []
    @Published var selected: Set<Int32> = []
    @Published var showSystem = false
    @Published var showVisible = false
    @Published var busy = false
    @Published var messages: [Int32: String] = [:]
    @Published var stuck: Set<Int32> = []
    @Published var keep: [String] = []
    @Published var banner: String?
    let keepList = KeepList()

    func refresh() {
        keep = keepList.load()
        let fresh = Inspector.scan()
        entries = fresh
        let alive = Set(fresh.map(\.snapshot.pid))
        selected = selected.intersection(alive)
        stuck = stuck.intersection(alive)
    }

    var groups: [(AppCategory, [AppEntry])] {
        var cats: [AppCategory] = [.menuBar, .helper]
        if showVisible { cats.append(.visible) }
        if showSystem { cats.append(.system) }
        return cats.map { c in (c, entries.filter { $0.category == c }) }.filter { !$0.1.isEmpty }
    }

    func isKept(_ e: AppEntry) -> Bool { KeepList.matches(e.snapshot, keep: Set(keep.map { $0.lowercased() })) }

    func toggleKeep(_ e: AppEntry) {
        let key = e.snapshot.bundleID ?? e.snapshot.name
        if isKept(e) {
            _ = try? keepList.remove(key)
            _ = try? keepList.remove(e.snapshot.name)
        } else {
            _ = try? keepList.add(key)
        }
        keep = keepList.load()
    }

    func quit(_ targets: [AppEntry], force: Bool) {
        guard !targets.isEmpty else { return }
        busy = true
        banner = nil
        Task.detached {
            let results: [(AppEntry, QuitOutcome)] = targets.map { ($0, Quitter.quit($0, force: force, timeout: 4, watch: 2)) }
            await MainActor.run {
                for (e, r) in results {
                    self.messages[e.snapshot.pid] = r.summary
                    if r == .stillRunning { self.stuck.insert(e.snapshot.pid) } else { self.stuck.remove(e.snapshot.pid) }
                }
                let done = results.filter { $0.1 == .quit }.count
                let back = results.filter { if case .relaunched = $0.1 { return true }; return false }
                var text = "Quit \(done) of \(results.count)."
                if !back.isEmpty { text += " \(back.map { $0.0.displayName }.joined(separator: ", ")) came back by itself." }
                if results.contains(where: { $0.1 == .stillRunning }) { text += " Some haven't quit yet. They may be asking you to save something: check them before you force quit." }
                self.banner = text
                self.selected.subtract(results.filter { $0.1 == .quit }.map { $0.0.snapshot.pid })
                self.busy = false
                self.refresh()
            }
        }
    }

    var quitAllTargets: [AppEntry] { BatchSelector.targets(from: entries, categories: [.menuBar], keepList: keep) }
    @Published var confirmQuitAll = false
    @Published var confirmForce: AppEntry?

    func quitAllBackground() {
        quit(quitAllTargets, force: false)
    }

    func disableRelaunch(_ e: AppEntry) {
        var lines: [String] = []
        for s in e.launchSources where s.relation == .launchesThisApp {
            let plan = RelaunchControl.plan(for: s.item)
            if plan.needsAdmin {
                lines.append("\(s.item.label) needs admin. Run in Terminal:\n" + plan.commands.map { $0.joined(separator: " ") }.joined(separator: "\n"))
            } else if plan.commands.isEmpty {
                NSWorkspace.shared.open(RelaunchControl.loginItemsSettingsURL)
                lines.append(plan.note)
            } else {
                let r = RelaunchControl.apply(plan)
                lines.append(r.ok ? "Turned off \(s.item.label). Undo: \(plan.undo.joined(separator: " && "))" : "Could not turn off \(s.item.label): \(r.output)")
            }
        }
        if lines.isEmpty {
            NSWorkspace.shared.open(RelaunchControl.loginItemsSettingsURL)
            lines.append("No launchd job starts \(e.displayName). Opened Login Items settings.")
        }
        banner = lines.joined(separator: "\n")
        refresh()
    }
}

struct Row: View {
    @ObservedObject var model: Model
    let entry: AppEntry

    var body: some View {
        let pid = entry.snapshot.pid
        HStack(spacing: 8) {
            Toggle("", isOn: Binding(
                get: { model.selected.contains(pid) },
                set: { on in if on { model.selected.insert(pid) } else { model.selected.remove(pid) } }))
                .labelsHidden()
                .disabled(entry.isProtected)
            Image(nsImage: icon)
                .resizable()
                .frame(width: 20, height: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    Text(entry.displayName).lineLimit(1)
                    if entry.relaunchesItself {
                        Image(systemName: "arrow.clockwise.circle")
                            .foregroundStyle(.orange)
                            .help("launchd restarts this app after it quits")
                    }
                    if model.isKept(entry) {
                        Image(systemName: "pin.fill").foregroundStyle(.secondary).help("On your keep list")
                    }
                }
                if let skip = BatchSelector.skipReason(entry.snapshot), !entry.isProtected, model.messages[pid] == nil {
                    Text(skip).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if let why = entry.protectionReason {
                    Text(why).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                } else if let msg = model.messages[pid] {
                    Text(msg).font(.caption).foregroundStyle(.orange).lineLimit(1)
                }
            }
            Spacer()
            if entry.isProtected {
                Image(systemName: "lock.fill").foregroundStyle(.secondary)
            } else if model.stuck.contains(pid) {
                Button("Force Quit") { model.confirmForce = entry }
                    .buttonStyle(.borderedProminent).tint(.red).controlSize(.small)
            } else {
                Button("Quit") { model.quit([entry], force: false) }
                    .controlSize(.small)
            }
        }
        .contextMenu {
            Button(model.isKept(entry) ? "Remove from keep list" : "Add to keep list") { model.toggleKeep(entry) }
            if !entry.isProtected {
                Button("Force Quit") { model.confirmForce = entry }
                Button("Stop it relaunching…") { model.disableRelaunch(entry) }
            }
            if let path = entry.snapshot.bundlePath {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            }
            Button("Copy bundle id") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(entry.snapshot.bundleID ?? entry.snapshot.name, forType: .string)
            }
        }
        .help(tooltip)
    }

    var icon: NSImage {
        if let p = entry.snapshot.bundlePath { return NSWorkspace.shared.icon(forFile: p) }
        return NSWorkspace.shared.icon(for: .unixExecutable)
    }

    var tooltip: String {
        var t = [entry.snapshot.bundleID ?? "", "pid \(entry.snapshot.pid)"]
        for s in entry.launchSources {
            t.append("\(s.item.domain.title): \(s.item.label)\(s.restartsApp ? " (restarts it)" : "")")
        }
        return t.filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }
    static let repoURL = URL(string: "https://github.com/Sanchit-hub/lingerless")!
    static var cliPath: String { Bundle.main.bundlePath + "/Contents/Resources/lingerless" }
}

struct SettingsMenu: View {
    @ObservedObject var model: Model
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Menu {
            Toggle("Open at login", isOn: Binding(get: { launchAtLogin }, set: setLaunchAtLogin))
            Button("Copy command-line install command") {
                let cmd = "sudo mkdir -p /usr/local/bin && sudo ln -sf '\(AppInfo.cliPath)' /usr/local/bin/lingerless"
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(cmd, forType: .string)
                model.banner = "Copied. Paste it in Terminal to get the `lingerless` command:\n\(cmd)"
            }
            .disabled(!FileManager.default.fileExists(atPath: AppInfo.cliPath))
            Divider()
            Button("Lingerless \(AppInfo.version) on GitHub") { NSWorkspace.shared.open(AppInfo.repoURL) }
            Button("Quit Lingerless") { NSApp.terminate(nil) }
        } label: {
            Image(systemName: "gearshape")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            model.banner = "Could not change Open at login: \(error.localizedDescription). Move Lingerless to Applications and try again."
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

struct Panel: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Lingerless").font(.headline)
                Spacer()
                Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.borderless).help("Refresh")
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(model.groups, id: \.0) { cat, items in
                        Text("\(cat.title) · \(items.count)").font(.caption.bold()).foregroundStyle(.secondary)
                            .padding(.top, 4)
                        ForEach(items) { e in Row(model: model, entry: e) }
                    }
                    if model.groups.isEmpty {
                        Text("No menu-bar or background apps running.").foregroundStyle(.secondary)
                    }
                }
                .padding(.trailing, 6)
            }
            .frame(height: 380)

            if let banner = model.banner {
                Text(banner).font(.caption).textSelection(.enabled)
                    .padding(6).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                Button("Quit selected (\(model.selected.count))") {
                    model.quit(model.entries.filter { model.selected.contains($0.snapshot.pid) }, force: false)
                }
                .disabled(model.selected.isEmpty || model.busy)
                Spacer()
                Button("Quit all menu-bar apps") { model.confirmQuitAll = true }
                    .disabled(model.busy || model.quitAllTargets.isEmpty)
                    .help("Everything in Menu-bar apps except protected apps and your keep list")
            }
            HStack {
                Toggle("Dock apps", isOn: $model.showVisible)
                Toggle("System", isOn: $model.showSystem)
                Spacer()
                if model.busy { ProgressView().controlSize(.small) }
                SettingsMenu(model: model)
            }
            .font(.caption)
            .toggleStyle(.checkbox)
        }
        .padding(12)
        .frame(width: 420)
        .onAppear { model.refresh() }
        .alert("Quit \(model.quitAllTargets.count) menu-bar apps?", isPresented: $model.confirmQuitAll) {
            Button("Quit All") { model.quitAllBackground() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(model.quitAllTargets.map(\.displayName).joined(separator: ", ")
                 + "\n\nEach app is asked to quit normally. Protected apps, updaters and your keep list are left alone.")
        }
        .alert("Force quit \(model.confirmForce?.displayName ?? "")?",
               isPresented: Binding(get: { model.confirmForce != nil }, set: { if !$0 { model.confirmForce = nil } })) {
            Button("Force Quit", role: .destructive) {
                if let e = model.confirmForce { model.quit([e], force: true) }
                model.confirmForce = nil
            }
            Button("Cancel", role: .cancel) { model.confirmForce = nil }
        } message: {
            Text("Force quitting stops the app at once. Anything it hasn't saved will be lost. If it's showing a save dialog, answer that instead.")
        }
    }
}

/// `--window` opens the same panel in a normal window (handy for screenshots and keyboard users).
final class AppDelegate: NSObject, NSApplicationDelegate {
    static var model: Model?
    var window: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard CommandLine.arguments.contains("--window"), let model = AppDelegate.model else { return }
        let w = NSWindow(contentViewController: NSHostingController(rootView: Panel(model: model)))
        w.title = "Lingerless"
        w.styleMask = [.titled, .closable, .miniaturizable]
        w.center()
        w.makeKeyAndOrderFront(nil)
        window = w
        runDebugScript(model: model, window: w)
    }

    /// Debug flags used to check the UI without screen-recording permission:
    ///   --snapshot <png>          save the window after the first scan
    ///   --quit-selected <bundle>  then tick that app, press "Quit selected", and save <png>-after.png
    private func runDebugScript(model: Model, window: NSWindow) {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count else { return }
        let path = args[i + 1]
        let target = args.firstIndex(of: "--quit-selected").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            Self.save(window, to: path)
            guard let target, let e = model.entries.first(where: { $0.snapshot.bundleID == target }) else { return }
            model.selected = [e.snapshot.pid]
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                Self.save(window, to: path.replacingOccurrences(of: ".png", with: "-selected.png"))
                model.quit(model.entries.filter { model.selected.contains($0.snapshot.pid) }, force: false)
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
                    Self.save(window, to: path.replacingOccurrences(of: ".png", with: "-after.png"))
                }
            }
        }
    }

    static func save(_ window: NSWindow, to path: String) {
        guard let view = window.contentView else { return }
        // PDF drawing includes SwiftUI text, which cacheDisplay(in:to:) leaves out.
        let pdf = view.dataWithPDF(inside: view.bounds)
        guard let image = NSImage(data: pdf) else { return }
        let size = NSSize(width: view.bounds.width * 2, height: view.bounds.height * 2)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.windowBackgroundColor.setFill()
        NSRect(origin: .zero, size: size).fill()
        image.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

@main
struct LingerlessApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model: Model

    init() {
        let m = Model()
        _model = StateObject(wrappedValue: m)
        AppDelegate.model = m
        NSApplication.shared.setActivationPolicy(.accessory)
    }

    var body: some Scene {
        MenuBarExtra {
            Panel(model: model)
        } label: {
            Image(systemName: "moon.zzz")
        }
        .menuBarExtraStyle(.window)
    }
}

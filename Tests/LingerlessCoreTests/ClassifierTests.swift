import Testing
import Foundation
@testable import LingerlessCore

// Snapshots modelled on real processes seen on macOS 27.

let warp = ProcessSnapshot(pid: 1507, name: "Cloudflare WARP", bundleID: "com.cloudflare.1dot1dot1dot1.macos",
                           bundlePath: "/Applications/Cloudflare WARP.app",
                           executablePath: "/Applications/Cloudflare WARP.app/Contents/MacOS/Cloudflare WARP",
                           policy: .accessory)
let chrome = ProcessSnapshot(pid: 1295, name: "Google Chrome", bundleID: "com.google.Chrome",
                             bundlePath: "/Applications/Google Chrome.app", policy: .regular)
let chromeHelper = ProcessSnapshot(pid: 2152, name: "Google Chrome Helper (Aperitif)", bundleID: "com.google.Chrome.helper",
                                   bundlePath: "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Framework.framework/Versions/158/Helpers/Google Chrome Helper (Aperitif).app",
                                   policy: .accessory)
let widget = ProcessSnapshot(pid: 1434, name: "Gemini", bundleID: "com.google.GeminiMacOS.WidgetExtension",
                             bundlePath: "/Applications/Gemini.app/Contents/PlugIns/GeminiWidgetExtension.appex",
                             policy: .prohibited)
let controlCenter = ProcessSnapshot(pid: 1109, name: "Control Centre", bundleID: "com.apple.controlcenter",
                                    bundlePath: "/System/Library/CoreServices/ControlCenter.app", policy: .accessory)
let finder = ProcessSnapshot(pid: 1317, name: "Finder", bundleID: "com.apple.finder",
                             bundlePath: "/System/Library/CoreServices/Finder.app", policy: .regular)
let sharingd = ProcessSnapshot(pid: 1066, name: "sharingd", bundleID: "com.apple.sharingd",
                               executablePath: "/usr/libexec/sharingd", policy: .prohibited)
let xcode = ProcessSnapshot(pid: 900, name: "Xcode", bundleID: "com.apple.dt.Xcode",
                            bundlePath: "/Applications/Xcode.app", policy: .regular)
let bgOnly = ProcessSnapshot(pid: 4000, name: "SyncAgent", bundleID: "com.example.syncagent",
                             bundlePath: "/Applications/SyncAgent.app", policy: .prohibited)

@Suite struct ClassifierTests {
    @Test func accessoryAppIsMenuBar() {
        #expect(Classifier.classify(warp) == .menuBar)
    }

    @Test func regularAppIsVisibleEvenIfMadeByApple() {
        #expect(Classifier.classify(chrome) == .visible)
        #expect(Classifier.classify(xcode) == .visible)
    }

    @Test func nestedAccessoryIsHelperNotMenuBar() {
        #expect(Classifier.classify(chromeHelper) == .helper)
        #expect(chromeHelper.parentAppPath == "/Applications/Google Chrome.app")
    }

    @Test func appExtensionIsHelper() {
        #expect(Classifier.classify(widget) == .helper)
        #expect(widget.parentAppPath == "/Applications/Gemini.app")
    }

    @Test func backgroundOnlyTopLevelAppIsHelper() {
        #expect(Classifier.classify(bgOnly) == .helper)
        #expect(bgOnly.parentAppPath == nil)
    }

    @Test func systemPathsAreSystem() {
        #expect(Classifier.classify(controlCenter) == .system)
        #expect(Classifier.classify(finder) == .system)
        #expect(Classifier.classify(sharingd) == .system)
    }

    @Test func topLevelAppHasNoParent() {
        #expect(warp.parentAppPath == nil)
    }

    @Test func displayNames() {
        let entries = ProtectionPolicy(ownPID: 1, ownBundleID: nil).entries(from: [widget, chromeHelper, warp])
        #expect(entries[0].displayName == "Gemini extension")
        #expect(entries[1].displayName == "Google Chrome Helper (Aperitif)") // already contains parent name
        #expect(entries[2].displayName == "Cloudflare WARP")
        let svc = ProcessSnapshot(pid: 1260, name: "ServiceExtension", bundlePath: "/Applications/WhatsApp.app/Contents/PlugIns/ServiceExtension.appex", policy: .prohibited)
        #expect(ProtectionPolicy(ownPID: 1, ownBundleID: nil).entries(from: [svc])[0].displayName == "ServiceExtension")
    }
}

@Suite struct ProtectionTests {
    let policy = ProtectionPolicy(ownPID: 77, ownBundleID: "dev.lingerless.app")

    func reason(_ s: ProcessSnapshot, running: [ProcessSnapshot] = []) -> String? {
        policy.protectionReason(for: s, category: Classifier.classify(s), running: running + [s])
    }

    @Test func coreProcessesAreProtected() {
        #expect(reason(finder) != nil)
        #expect(reason(controlCenter) != nil)
        let ws = ProcessSnapshot(pid: 400, name: "WindowServer", executablePath: "/opt/odd/WindowServer", policy: .prohibited)
        #expect(reason(ws) != nil, "matched by name even outside /System")
        let lw = ProcessSnapshot(pid: 617, name: "loginwindow", bundleID: "com.apple.loginwindow", policy: .accessory)
        #expect(reason(lw) != nil)
    }

    @Test func securitySoftwareIsProtected() {
        let falcon = ProcessSnapshot(pid: 500, name: "Falcon", bundleID: "com.crowdstrike.falcon.UserAgent",
                                     bundlePath: "/Applications/Falcon.app", policy: .accessory)
        #expect(reason(falcon) == "Security or device-management software")
        let upper = ProcessSnapshot(pid: 501, name: "Agent", bundleID: "COM.SentinelOne.agent",
                                    bundlePath: "/Applications/S1.app", policy: .accessory)
        #expect(reason(upper) != nil, "case-insensitive")
    }

    @Test func selfIsProtected() {
        let me = ProcessSnapshot(pid: 77, name: "Lingerless", bundleID: "dev.lingerless.app", policy: .accessory)
        #expect(reason(me) == "This is Lingerless itself")
    }

    @Test func helperOfRunningAppIsProtected() {
        #expect(reason(chromeHelper, running: [chrome]) == "Part of Google Chrome. Quit Google Chrome instead")
    }

    @Test func orphanHelperIsNotProtected() {
        #expect(reason(chromeHelper, running: []) == nil)
    }

    @Test func ordinaryMenuBarAppIsNotProtected() {
        #expect(reason(warp) == nil)
        #expect(reason(bgOnly) == nil)
    }

    @Test func allSystemProcessesAreProtected() {
        #expect(reason(sharingd) == "Part of macOS")
    }
}

@Suite struct BatchTests {
    let entries = ProtectionPolicy(ownPID: 77, ownBundleID: nil)
        .entries(from: [warp, chrome, chromeHelper, widget, controlCenter, finder, bgOnly,
                        ProcessSnapshot(pid: 3000, name: "Kivi", bundleID: "ai.sarvam.Kivi",
                                        bundlePath: "/Applications/Kivi.app", policy: .accessory)])

    func pids(_ list: [AppEntry]) -> Set<Int32> { Set(list.map(\.snapshot.pid)) }

    @Test func defaultTakesMenuBarAppsAndUnprotectedHelpers() {
        let t = BatchSelector.targets(from: entries, keepList: [])
        // WARP, Kivi, orphaned-looking widget, background-only app. Never Chrome, its helper,
        // Control Centre or Finder.
        #expect(pids(t) == [1507, 3000, 1434, 4000])
    }

    @Test func menuBarOnly() {
        let t = BatchSelector.targets(from: entries, categories: [.menuBar], keepList: [])
        #expect(pids(t) == [1507, 3000])
    }

    @Test func keepListByBundleIDOrNameIgnoresCase() {
        let t = BatchSelector.targets(from: entries, categories: [.menuBar], keepList: ["COM.CLOUDFLARE.1dot1dot1dot1.macos", "kivi"])
        #expect(t.isEmpty)
    }

    @Test func protectedNeverSelectedEvenWhenAskedForEveryGroup() {
        let t = BatchSelector.targets(from: entries, categories: Set(AppCategory.allCases), keepList: [])
        #expect(!pids(t).contains(1317))   // Finder
        #expect(!pids(t).contains(1109))   // Control Centre
        #expect(!pids(t).contains(2152))   // helper of running Chrome
        #expect(pids(t).contains(1295))    // Chrome itself is a normal app
    }
}

@Suite struct KeepListTests {
    @Test func roundTripDedupesCaseInsensitively() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lingerless-test-\(UUID()).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let list = KeepList(fileURL: url)
        #expect(list.load().isEmpty)
        try list.add("ai.sarvam.Kivi")
        try list.add("AI.SARVAM.KIVI")
        try list.add("Vorssaint")
        #expect(list.load() == ["ai.sarvam.Kivi", "Vorssaint"])
        try list.remove("vorssaint")
        #expect(list.load() == ["ai.sarvam.Kivi"])
    }
}

@Suite struct LaunchSourceTests {
    @Test func parsesKeepAliveBoolAndDict() {
        let a = LaunchItem.parse(["Label": "x", "KeepAlive": true, "ProgramArguments": ["/bin/x", "-v"]], plistPath: nil, domain: .userAgent)
        #expect(a?.keepAlive == true)
        #expect(a?.program == "/bin/x")
        let b = LaunchItem.parse(["Label": "y", "KeepAlive": ["SuccessfulExit": false], "Program": "/bin/y"], plistPath: nil, domain: .userAgent)
        #expect(b?.keepAlive == true)
        let c = LaunchItem.parse(["Label": "z"], plistPath: nil, domain: .userAgent)
        #expect(c?.keepAlive == false)
        #expect(LaunchItem.parse(["KeepAlive": true], plistPath: nil, domain: .userAgent) == nil)
    }

    @Test func warpDaemonIsCompanionNotRelaunch() {
        let daemon = LaunchItem(label: "com.cloudflare.1dot1dot1dot1.macos.warp.daemon",
                                program: "/Applications/Cloudflare WARP.app/Contents/Resources/CloudflareWARP",
                                domain: .daemon, keepAlive: true)
        let sources = LaunchItem.matching(warp, in: [daemon])
        #expect(sources.count == 1)
        #expect(sources[0].relation == .companion)
        #expect(!sources[0].restartsApp)
    }

    @Test func agentRunningTheAppWithKeepAliveRelaunches() {
        let agent = LaunchItem(label: "com.example.syncagent",
                               program: "/Applications/SyncAgent.app/Contents/MacOS/SyncAgent",
                               domain: .userAgent, keepAlive: true)
        let entry = ProtectionPolicy(ownPID: 1, ownBundleID: nil).entries(from: [bgOnly], launchItems: [agent])[0]
        #expect(entry.relaunchesItself)
    }

    @Test func unrelatedAgentDoesNotMatch() {
        let other = LaunchItem(label: "com.google.keystone.agent", program: "/Users/me/Library/Google/x", domain: .userAgent, keepAlive: true)
        #expect(LaunchItem.matching(warp, in: [other]).isEmpty)
    }

    @Test func launchctlListSkipsPlainAppLaunches() {
        let out = """
        PID\tStatus\tLabel
        1507\t0\tapplication.com.cloudflare.1dot1dot1dot1.macos.37436622.37436627
        -\t0\tcom.apple.idle
        4000\t0\tcom.example.syncagent
        """
        #expect(LaunchItem.parseLaunchctlList(out) == [4000: "com.example.syncagent"])
    }

    @Test func loadedJobOwningPIDCountsAsRelaunching() {
        let e = ProtectionPolicy(ownPID: 1, ownBundleID: nil)
            .entries(from: [bgOnly], launchdJobsByPID: [4000: "com.example.syncagent"])[0]
        #expect(e.relaunchesItself)
    }

    @Test func userAgentPlanNeedsNoAdminAndHasUndo() {
        let item = LaunchItem(label: "com.example.syncagent", plistPath: "/Users/me/Library/LaunchAgents/com.example.syncagent.plist",
                              domain: .userAgent, keepAlive: true)
        let plan = RelaunchControl.plan(for: item, uid: 501)
        #expect(!plan.needsAdmin)
        #expect(plan.commands.first == ["/bin/launchctl", "disable", "gui/501/com.example.syncagent"])
        #expect(plan.undo.first == "launchctl enable gui/501/com.example.syncagent")
    }

    @Test func daemonPlanIsNeverAppliedAutomatically() {
        let item = LaunchItem(label: "d", plistPath: "/Library/LaunchDaemons/d.plist", domain: .daemon, keepAlive: true)
        let plan = RelaunchControl.plan(for: item)
        #expect(plan.needsAdmin)
        #expect(RelaunchControl.apply(plan).ok == false)
    }
}

@Suite struct NamingTests {
    let policy = ProtectionPolicy(ownPID: 1, ownBundleID: nil)

    @Test func sparkleUpdatersGetTheirOwnerFolder() {
        let a = ProcessSnapshot(pid: 10, name: "Updater", bundleID: "org.sparkle-project.Sparkle.Updater",
                                bundlePath: "/Users/me/Library/Caches/ai.sarvam.Kivi/org.sparkle-project.Sparkle/Launcher/x/Updater.app",
                                policy: .accessory)
        #expect(a.supportFolderOwner == "ai.sarvam.Kivi")
        var e = policy.entries(from: [a])[0]
        #expect(e.displayName == "Updater (ai.sarvam.Kivi)")
        e.ownerName = "Kivi"
        #expect(e.displayName == "Updater (Kivi)")
    }

    @Test func appsInApplicationsHaveNoOwnerFolder() {
        #expect(warp.supportFolderOwner == nil)
    }

    @Test func helperUsesMoreSpecificBundleFileName() {
        let h = ProcessSnapshot(pid: 11, name: "Google Chrome", bundleID: "com.google.Chrome.helper.alerts",
                                bundlePath: "/Applications/Google Chrome.app/Contents/Frameworks/F.framework/Helpers/Google Chrome Helper (Alerts).app",
                                policy: .prohibited)
        #expect(policy.entries(from: [h])[0].displayName == "Google Chrome Helper (Alerts)")
    }

    @Test func lingerlessAppIsProtectedFromTheCLI() {
        let app = ProcessSnapshot(pid: 12, name: "Lingerless", bundleID: "dev.lingerless.app",
                                  bundlePath: "/Applications/Lingerless.app", policy: .accessory)
        #expect(policy.entries(from: [app])[0].isProtected)
    }
}

@Suite struct SafetyTests {
    let policy = ProtectionPolicy(ownPID: 1, ownBundleID: nil)

    @Test func quitAllSkipsUpdatersButTheyStayQuittableAlone() {
        let sparkle = ProcessSnapshot(pid: 20, name: "Updater", bundleID: "org.sparkle-project.Sparkle.Updater",
                                      bundlePath: "/Users/me/Library/Caches/ai.sarvam.Kivi/org.sparkle-project.Sparkle/Launcher/x/Updater.app",
                                      policy: .accessory)
        let ms = ProcessSnapshot(pid: 21, name: "Microsoft AutoUpdate", bundleID: "com.microsoft.autoupdate2",
                                 bundlePath: "/Library/Application Support/Microsoft/MAU2.0/Microsoft AutoUpdate.app", policy: .accessory)
        let entries = policy.entries(from: [sparkle, ms, warp])
        #expect(Set(BatchSelector.targets(from: entries, keepList: []).map(\.snapshot.pid)) == [1507])
        #expect(!entries[0].isProtected)
        #expect(BatchSelector.skipReason(sparkle) != nil)
        #expect(BatchSelector.skipReason(warp) == nil)
    }

    @Test func stillRunningMessageNeverPushesForceQuit() {
        #expect(QuitOutcome.stillRunning.summary.contains("save"))
        #expect(!QuitOutcome.stillRunning.summary.lowercased().hasPrefix("try force"))
    }
}

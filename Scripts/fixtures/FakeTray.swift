// Test apps for Lingerless: LSUIElement, one menu-bar icon, no Dock icon, not in Force Quit.
// The executable name picks the behaviour:
//   FakeTray / FakeSticky  quit normally
//   FakeStubborn           refuses to quit (like an app with an unsaved document)
//   FakeSlow               takes 8 seconds to quit
import AppKit
let name = ProcessInfo.processInfo.processName
final class D: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "☁︎" + String(name.dropFirst(4).prefix(2))
        let m = NSMenu(); m.addItem(withTitle: "Quit \(name)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        switch name {
        case "FakeStubborn":
            return .terminateCancel
        case "FakeSlow":
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { sender.reply(toApplicationShouldTerminate: true) }
            return .terminateLater
        default:
            return .terminateNow
        }
    }
}
let app = NSApplication.shared
let d = D(); app.delegate = d
app.run()

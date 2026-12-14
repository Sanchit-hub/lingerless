// A WARP-style test app: LSUIElement, one menu-bar icon, no Dock icon, not in Force Quit.
import AppKit
final class D: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    func applicationDidFinishLaunching(_ n: Notification) {
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "☁︎FT"
        let m = NSMenu(); m.addItem(withTitle: "Quit FakeTray", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = m
    }
}
let app = NSApplication.shared
let d = D(); app.delegate = d
app.run()

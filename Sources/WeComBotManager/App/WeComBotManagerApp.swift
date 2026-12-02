import AppKit
import SwiftUI

@main
struct WeComBotManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("机器人渠道管理", id: "main") {
            ContentView(store: delegate.store)
                .frame(minWidth: 780, minHeight: 550)
        }
        .defaultSize(width: 960, height: 660)
        .windowResizability(.contentMinSize)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = WorkspaceStore()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.stopAll()
    }
}

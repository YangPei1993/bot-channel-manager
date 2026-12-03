import AppKit
import SwiftUI

@main
struct WeComBotManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("机器人渠道管理", id: "main") {
            ContentView(store: delegate.store)
                .frame(minWidth: 880, minHeight: 600)
                .tint(AppTheme.brandPrimary)
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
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

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if store.isExiting { return .terminateLater }
        guard store.beginExit() else { return .terminateNow }
        Task {
            let stopped = await store.waitForExit()
            sender.reply(toApplicationShouldTerminate: stopped)
        }
        return .terminateLater
    }
}

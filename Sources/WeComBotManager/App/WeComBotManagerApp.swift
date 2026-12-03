import AppKit
import SwiftUI

private let mainWindowID = "main"

private enum MainWindowRoute: String, Codable, Hashable {
    case dashboard
}

@main
struct WeComBotManagerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup("机器人渠道管理", id: mainWindowID, for: MainWindowRoute.self) { _ in
            MainWindowContent(delegate: delegate)
        } defaultValue: {
            .dashboard
        }
        .defaultSize(width: 1080, height: 720)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
    }
}

private struct MainWindowContent: View {
    @Environment(\.openWindow) private var openWindow
    let delegate: AppDelegate

    var body: some View {
        ContentView(store: delegate.store)
            .frame(minWidth: 880, minHeight: 600)
            .tint(AppTheme.brandPrimary)
            .onAppear { delegate.openMainWindow = openWindow }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = WorkspaceStore()
    var openMainWindow: OpenWindowAction?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        guard !store.isExiting else { return false }
        guard let openMainWindow else { return true }

        if sender.isHidden {
            sender.unhide(nil)
        }
        sender.activate()
        openMainWindow(id: mainWindowID, value: MainWindowRoute.dashboard)
        return false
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

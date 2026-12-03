import AppKit
import Darwin
import Foundation

guard CommandLine.arguments.count == 2 else { exit(EXIT_FAILURE) }

func isAlive(_ application: NSRunningApplication) -> Bool {
    let pid = application.processIdentifier
    guard pid > 0 else { return false }
    return kill(pid, 0) == 0 || errno == EPERM
}

let applications = NSRunningApplication.runningApplications(withBundleIdentifier: CommandLine.arguments[1])
for application in applications where isAlive(application) {
    if !application.terminate() && isAlive(application) {
        FileHandle.standardError.write(Data("无法请求正在运行的机器人渠道管理正常退出。\n".utf8))
        exit(EXIT_FAILURE)
    }
}

let deadline = Date(timeIntervalSinceNow: 15)
while applications.contains(where: isAlive) {
    guard Date() < deadline else {
        FileHandle.standardError.write(Data("机器人渠道管理尚未退出。等待渠道停止后可重试。\n".utf8))
        exit(EXIT_FAILURE)
    }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
}

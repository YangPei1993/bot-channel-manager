import Foundation
import AppKit
import CryptoKit

struct BridgeRuntime {
    static let home = FileManager.default.homeDirectoryForCurrentUser
    static let directory = home.appending(path: "Library/Application Support/WeComBotManager", directoryHint: .isDirectory)
    static let workspaceFile = directory.appending(path: "workspace.json")
    static let requestLog = directory.appending(path: "requests/history.sqlite")
    static let runtime = directory.appending(path: "runtime/node_modules", directoryHint: .isDirectory)
    static let node: URL = {
        let storedPath = (try? String(contentsOf: directory.appending(path: "node-path"), encoding: .utf8))?.trimmed
        let searchPath = ProcessInfo.processInfo.environment["PATH"] ?? ""
        let candidates = [storedPath, "/opt/homebrew/opt/node@24/bin/node", "/opt/homebrew/opt/node/bin/node",
                          "/usr/local/opt/node@24/bin/node", "/usr/local/opt/node/bin/node"].compactMap { $0 }
            + searchPath.split(separator: ":").map { "\($0)/node" }
        return URL(filePath: candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) })
                   ?? "/opt/homebrew/opt/node/bin/node")
    }()
    static let bridge = runtime.appending(path: "wecom-agent-bridge/dist/index.js")
    static let openMausBot = runtime.appending(path: "openmausbot/cli.js")
    static let defaultCodex: URL = {
        let bundled = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
        if FileManager.default.isExecutableFile(atPath: bundled) { return URL(filePath: bundled) }
        return URL(filePath: (try? executablePath("codex")) ?? "/opt/homebrew/bin/codex")
    }()

    static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        let userBin = home.appending(path: ".local/bin").path
        let userPath = environment["PATH"] ?? ""
        environment["PATH"] = "\(node.deletingLastPathComponent().path):/opt/homebrew/bin:\(userBin):/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin:\(userPath)"
        return environment
    }

    static func makeDirectory(_ path: URL) throws {
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
    }

    static func savePrivate(_ data: Data, to path: URL) throws {
        try data.write(to: path, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path.path)
    }

    static func entry(for platform: ChannelPlatform) throws -> URL {
        let resource = platform == .wecom ? "wecom-entry.mjs" : "channels/launcher.mjs"
        guard let entry = Bundle.main.resourceURL?.appending(path: resource),
              FileManager.default.fileExists(atPath: entry.path) else {
            throw WorkspaceError.message("安装包缺少渠道入口。")
        }
        return entry
    }

    static func arguments(_ action: String, for channel: ChannelConfiguration, config: URL) -> [String] {
        var arguments = [action, "--config", config.path]
        if channel.platform == .wecom {
            arguments.insert(contentsOf: [bridge.path, channel.access.rawValue], at: 0)
        }
        return arguments
    }

    static func settings(for channel: ChannelConfiguration, profile: BotProfile,
                         detectedExecutable: String?) throws -> [String: Any] {
        guard channel.hasCredential else {
            throw WorkspaceError.message("请填写\(channel.platform.title)的全部连接凭证。")
        }
        guard channel.expiryHours.isFinite, channel.expiryHours >= 0 else {
            throw WorkspaceError.message("会话过期时间须为非负小时数。")
        }

        let defaultDirectory = directory.appending(path: "work")
        try makeDirectory(defaultDirectory)
        let work = profile.workingDirectory.trimmed.isEmpty
            ? defaultDirectory.path : NSString(string: profile.workingDirectory.trimmed).expandingTildeInPath
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: work, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw WorkspaceError.message("机器人的工作目录不存在。")
        }
        guard let wrapper = Bundle.main.url(forResource: "backend", withExtension: "mjs") else {
            throw WorkspaceError.message("安装包缺少后端入口。")
        }

        let command: [String]
        let input: InputMode
        switch profile.kind {
        case .openMausBot:
            guard !profile.target.trimmed.isEmpty else {
                throw WorkspaceError.message("请先在 OpenMausBot 配置中选择或填写机器人或频道。")
            }
            command = [node.path, wrapper.path, "openmausbot", openMausBot.path,
                       profile.target.trimmed, profile.targetType.rawValue]
            input = .stdin
        case .codex, .claude, .gemini, .opencode, .cursor:
            let path = profile.executable.trimmed
            let available = path.isEmpty ? detectedExecutable ?? (profile.kind == .codex ? defaultCodex.path : nil) : path
            guard let available else {
                throw WorkspaceError.message("请在「本机 CLI」中检测或安装\(profile.kind.title)，或填写可执行文件路径。")
            }
            command = [node.path, wrapper.path, profile.kind.rawValue, try executablePath(available), profile.target.trimmed]
                + (profile.kind == .codex ? ["", channel.codexSandbox.rawValue] : [])
            input = .stdin
        case .custom:
            let executable = try executablePath(profile.executable.trimmed)
            let lines = profile.arguments.components(separatedBy: .newlines).filter { !$0.isEmpty }
            if profile.inputMode == .arg && !lines.contains(where: { $0.contains("{prompt}") }) {
                throw WorkspaceError.message("使用命令参数输入时，参数中至少需要一个 {prompt} 占位符。")
            }
            command = [executable] + lines
            input = profile.inputMode
        }

        let contextIdentity = [channel.id.uuidString, channel.connectionKey, profile.id.uuidString].joined(separator: "\n")
        let contextScope = SHA256.hash(data: Data(contextIdentity.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let instructions = channel.promptMarkdownText.trimmed
        let generic: [String: Any] = [
            "command": command, "promptVia": input.rawValue, "timeoutMs": 810_000,
            "streamSource": profile.kind == .custom ? "stdout" : "events",
            "instructions": profile.kind == .custom ? instructions : "",
            "context": ["scope": contextScope, "directory": directory.appending(path: "sessions").path,
                        "expiryHours": channel.expiryHours,
                        "instructions": profile.kind == .custom ? "" : instructions]
        ]
        var settings: [String: Any]
        if channel.platform != .wecom {
            settings = [
                "platform": channel.platform.rawValue,
                "credentials": ["id": channel.botID.trimmed, "secret": channel.secret.trimmed,
                                "appToken": (channel.appToken ?? "").trimmed],
                "allowedUsers": channel.users,
                "access": channel.access.rawValue,
                "disabledReply": channel.disabledReplyDraft.trimmed,
                "workDir": work,
                "generic": generic,
                "moduleRoot": runtime.path
            ]
        } else {
            settings = ["logLevel": "info", "disabledReply": channel.disabledReplyDraft.trimmed, "bots": [[
                "id": channel.id.uuidString.lowercased(),
                "botId": channel.botID.trimmed,
                "secret": channel.secret.trimmed,
                "allowedUsers": channel.allowedUsersForWeCom,
                "workDir": work,
                "adapter": "generic",
                "generic": generic
            ]]]
        }
        settings["streamingReplies"] = channel.streamsReplies
        if channel.platform == .weixin {
            settings["credentials"] = [
                "id": channel.botID.trimmed, "secret": channel.secret.trimmed,
                "baseURL": channel.weixinBaseURL ?? "https://ilinkai.weixin.qq.com"
            ]
            settings["weixinStateDirectory"] = directory.appending(path: "weixin").path
        }
        settings["streamingPreference"] = ["path": workspaceFile.path, "channelID": channel.id.uuidString.lowercased()]
        if channel.recordsRequests {
            settings["requestLog"] = [
                "path": requestLog.path, "channelId": channel.id.uuidString.lowercased(),
                "channelName": channel.name, "platform": channel.platform.rawValue,
                "backendName": profile.name.trimmed.isEmpty ? profile.kind.title : profile.name
            ]
        }
        return settings
    }

    static func executablePath(_ value: String) throws -> String {
        guard !value.isEmpty else { throw WorkspaceError.message("请填写可执行文件。") }
        let expanded = NSString(string: value).expandingTildeInPath
        let candidates = expanded.contains("/") ? [expanded] :
            (environment["PATH"] ?? "").split(separator: ":").map { "\($0)/\(expanded)" }
        guard let path = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) else {
            throw WorkspaceError.message("找不到可执行文件。电脑上的实际路径可以直接粘贴到配置里。")
        }
        return path
    }

    static func command(entry: URL, arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = node
        process.arguments = [entry.path] + arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        return process
    }

    static func capture(entry: URL, arguments: [String]) async throws -> (Int32, String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = command(entry: entry, arguments: arguments)
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

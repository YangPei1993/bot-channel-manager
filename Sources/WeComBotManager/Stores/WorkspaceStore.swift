import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class WorkspaceStore {
    var workspace = Workspace.initial
    var targets: [OpenMausTarget] = []
    var notice = ""
    var openMausBotStatus = "正在读取 OpenMausBot…"
    var linking = false
    var detectedCLIs: [BackendKind: DetectedCLI] = [:]
    var scanningCLIs = false
    var installingCLIs: Set<BackendKind> = []
    private(set) var checkingChannels: Set<UUID> = []
    var statuses: [UUID: String] = [:]
    var logs: [UUID: String] = [:]

    @ObservationIgnored private var running: [UUID: Process] = [:]
    @ObservationIgnored private var runningConnections: [UUID: String] = [:]
    @ObservationIgnored private var logLineRemainders: [UUID: String] = [:]
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private(set) var isExiting = false
    @ObservationIgnored private let workspaceFile = BridgeRuntime.workspaceFile
    @ObservationIgnored private let runningDirectory = BridgeRuntime.directory.appending(path: "channels")

    init() {
        do {
            try BridgeRuntime.makeDirectory(BridgeRuntime.directory)
            try BridgeRuntime.makeDirectory(runningDirectory)
            if FileManager.default.fileExists(atPath: workspaceFile.path) {
                workspace = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: workspaceFile))
            } else {
                try saveWorkspace()
            }
        } catch {
            canSave = false
            notice = "本地工作区读取失败：\(error.localizedDescription)"
        }
    }

    func save() {
        do {
            try saveWorkspace()
            notice = "配置已保存。"
        } catch {
            notice = "保存失败：\(error.localizedDescription)"
        }
    }

    func setStreaming(_ enabled: Bool, for id: UUID) {
        guard let index = workspace.channels.firstIndex(where: { $0.id == id }) else { return }
        do {
            var saved = try JSONDecoder().decode(Workspace.self, from: Data(contentsOf: workspaceFile))
            guard let savedIndex = saved.channels.firstIndex(where: { $0.id == id }) else {
                throw WorkspaceError.message("请先保存渠道配置。")
            }
            saved.channels[savedIndex].streamsReplies = enabled
            try saveWorkspace(saved)
            workspace.channels[index].streamsReplies = enabled
            notice = enabled ? "流式回复已开启，下一条消息生效。" : "流式回复已关闭，下一条消息生效。"
        } catch {
            notice = "保存流式回复设置失败：\(error.localizedDescription)"
        }
    }

    private func saveWorkspace(_ persisted: Workspace? = nil) throws {
        guard canSave else {
            throw WorkspaceError.message("无法写入已有配置，请检查工作区文件。")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try BridgeRuntime.savePrivate(encoder.encode(persisted ?? workspace), to: workspaceFile)
    }

    func addBot(_ kind: BackendKind = .custom) -> UUID {
        let profile = BotProfile(name: kind == .custom ? "新机器人" : kind.title, kind: kind)
        workspace.profiles.append(profile)
        save()
        return profile.id
    }

    func refreshCLIs() async {
        guard !scanningCLIs else { return }
        scanningCLIs = true
        defer { scanningCLIs = false }
        await withTaskGroup(of: (BackendKind, DetectedCLI?).self) { group in
            for option in AgentCLI.supported {
                group.addTask { (option.kind, await AgentCLIService.detect(option)) }
            }
            for await (kind, found) in group where !installingCLIs.contains(kind) {
                detectedCLIs[kind] = found
            }
        }
    }

    func installCLI(_ option: AgentCLI) async {
        guard installingCLIs.insert(option.kind).inserted else { return }
        defer { installingCLIs.remove(option.kind) }
        do {
            detectedCLIs[option.kind] = try await AgentCLIService.install(option)
            notice = "\(option.kind.title) 已安装。可按下方命令在终端登录。"
        } catch {
            notice = "\(option.kind.title) 安装失败。请检查 Node.js、npm 和网络，或使用官方安装说明。"
        }
    }

    func addChannel(_ platform: ChannelPlatform) -> UUID {
        let channel = ChannelConfiguration(name: platform.title, profileID: workspace.profiles.first?.id,
                                           platform: platform)
        workspace.channels.append(channel)
        save()
        return channel.id
    }

    func deleteBot(_ id: UUID) -> Bool {
        guard !workspace.channels.contains(where: { $0.profileID == id }) else {
            notice = "这个机器人仍有渠道绑定。请先给该渠道选择其他机器人。"
            return false
        }
        workspace.profiles.removeAll { $0.id == id }
        save()
        return true
    }

    func deleteChannel(_ id: UUID) {
        stop(id)
        workspace.channels.removeAll { $0.id == id }
        save()
    }

    func openMausBotApp() {
        NSWorkspace.shared.openApplication(at: URL(filePath: "/Applications/OpenMausBot.app"),
                                          configuration: .init())
    }

    func linkOpenMausBot() async {
        guard !linking else { return }
        linking = true
        defer { linking = false }
        openMausBotApp()
        openMausBotStatus = "请在 OpenMausBot 弹出的连接卡片上点「允许」。"
        do {
            let (status, _) = try await BridgeRuntime.capture(entry: BridgeRuntime.openMausBot,
                                                               arguments: ["login", "--scope", "chat"])
            if status == 0 {
                await refreshOpenMausBot()
            } else {
                openMausBotStatus = "未获得聊天授权。在 OpenMausBot 中确认后可重试。"
            }
        } catch {
            openMausBotStatus = "连接失败：\(error.localizedDescription)"
        }
    }

    func refreshOpenMausBot() async {
        do {
            async let bots = fetchTargets("bots", type: .bot)
            async let rooms = fetchTargets("channels", type: .room)
            async let identity = BridgeRuntime.capture(entry: BridgeRuntime.openMausBot,
                                                       arguments: ["whoami", "--json"])
            targets = try await bots + rooms
            let (_, json) = try await identity
            let result = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
            let session = result?["session"] as? [String: Any]
            let authorized = session?["kind"] as? String
            openMausBotStatus = authorized == nil || authorized == "loopback"
                ? "已读取机器人和频道 · 首次发消息需授权"
                : "已授权 · \(targets.count) 个机器人和频道"
        } catch {
            targets = []
            openMausBotStatus = "暂时无法读取 OpenMausBot，请确认桌面应用正在运行。"
        }
    }

    private func fetchTargets(_ collection: String, type: TargetType) async throws -> [OpenMausTarget] {
        let (status, output) = try await BridgeRuntime.capture(entry: BridgeRuntime.openMausBot,
                                                              arguments: [collection, "--json"])
        guard status == 0,
              let object = try JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any],
              let items = object[collection] as? [[String: Any]] else {
            throw WorkspaceError.message("OpenMausBot 列表暂不可用。")
        }
        return items.compactMap {
            guard let id = $0["id"] as? String, let name = $0["name"] as? String else { return nil }
            return OpenMausTarget(id: id, name: name, type: type)
        }
    }

    func start(_ channelID: UUID) {
        guard !isExiting, running[channelID] == nil else { return }
        do {
            let (channel, profile) = try resolve(channelID)
            if runningConnections.values.contains(channel.connectionKey) {
                throw WorkspaceError.message("该机器人已由另一个本地渠道连接。")
            }

            try saveWorkspace()
            let entry = try BridgeRuntime.entry(for: channel.platform)
            let config = try writeBridgeConfig(channel, profile: profile)
            let process = BridgeRuntime.command(entry: entry,
                arguments: BridgeRuntime.arguments("start", for: channel, config: config))
            let pipe = Pipe()
            let handle = pipe.fileHandleForReading
            process.standardOutput = pipe
            process.standardError = pipe
            handle.readabilityHandler = { [weak self] file in
                let data = file.availableData
                if data.isEmpty {
                    file.readabilityHandler = nil
                    return
                }
                Task { @MainActor in
                    self?.record(String(decoding: data, as: UTF8.self), channel: channel)
                }
            }
            process.terminationHandler = { [weak self] process in
                let status = process.terminationStatus
                Task { @MainActor in
                    self?.finished(channelID, code: status, config: config)
                }
            }
            logs[channelID] = ""
            statuses[channelID] = "连接中"
            running[channelID] = process
            runningConnections[channelID] = channel.connectionKey
            do {
                try process.run()
            } catch {
                running[channelID] = nil
                runningConnections[channelID] = nil
                handle.readabilityHandler = nil
                try? FileManager.default.removeItem(at: config)
                throw error
            }
            notice = "正在连接\(channel.platform.title) · \(channel.access.title)"
        } catch {
            statuses[channelID] = "启动失败"
            notice = "启动失败：\(error.localizedDescription)"
        }
    }

    func check(_ channelID: UUID) async {
        guard checkingChannels.insert(channelID).inserted else { return }
        defer { checkingChannels.remove(channelID) }
        do {
            let (channel, profile) = try resolve(channelID)
            let config = try writeBridgeConfig(channel, profile: profile, suffix: "-check-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: config) }
            let (status, output) = try await BridgeRuntime.capture(entry: BridgeRuntime.entry(for: channel.platform),
                arguments: BridgeRuntime.arguments("check", for: channel, config: config))
            if status == 0 {
                notice = "配置校验通过。启动渠道后可验证\(channel.platform.title)的实际连接。"
            } else if let message = output.split(separator: "\n").first(where: { $0.hasPrefix("配置错误：") }) {
                notice = String(message)
            } else {
                notice = "桥接器未通过配置校验，请检查渠道和机器人设置。"
            }
        } catch {
            notice = "配置校验失败：\(error.localizedDescription)"
        }
    }

    func clearLog(_ id: UUID) {
        logs[id] = ""
        logLineRemainders[id] = nil
        notice = "运行日志已清空。"
    }

    var connectedChannelCount: Int {
        workspace.channels.filter { statuses[$0.id] == "已连接" }.count
    }

    var runningChannelCount: Int {
        workspace.channels.filter { isRunning($0.id) }.count
    }

    func profile(for channel: ChannelConfiguration) -> BotProfile? {
        workspace.profiles.first { $0.id == channel.profileID }
    }

    func channels(using profileID: UUID) -> [ChannelConfiguration] {
        workspace.channels.filter { $0.profileID == profileID }
    }

    func isRunning(_ id: UUID) -> Bool {
        if let status = statuses[id] {
            return ["连接中", "已连接", "正在重连", "正在停止"].contains(status)
        }
        return false
    }

    func stop(_ id: UUID) {
        guard statuses[id] != "正在停止", let process = running[id], process.isRunning else { return }
        statuses[id] = "正在停止"
        process.terminate()
    }

    func stopAll() {
        for id in Array(running.keys) { stop(id) }
    }

    func beginExit() -> Bool {
        guard !running.isEmpty else { return false }
        isExiting = true
        stopAll()
        return true
    }

    func waitForExit() async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + .seconds(8)
        while !running.isEmpty && clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        if running.isEmpty { return true }
        isExiting = false
        notice = "渠道仍在停止，请稍后再退出。"
        return false
    }

    private func resolve(_ id: UUID) throws -> (ChannelConfiguration, BotProfile) {
        guard let channel = workspace.channels.first(where: { $0.id == id }),
              let profile = workspace.profiles.first(where: { $0.id == channel.profileID }) else {
            throw WorkspaceError.message("请给渠道绑定一个机器人。")
        }
        return (channel, profile)
    }

    private func writeBridgeConfig(_ channel: ChannelConfiguration, profile: BotProfile, suffix: String = "") throws -> URL {
        let settings = try BridgeRuntime.settings(for: channel, profile: profile,
            detectedExecutable: detectedCLIs[profile.kind]?.path)
        let config = runningDirectory.appending(path: channel.id.uuidString + suffix + ".json")
        try BridgeRuntime.savePrivate(JSONSerialization.data(withJSONObject: settings, options: .prettyPrinted), to: config)
        return config
    }

    private func finished(_ id: UUID, code: Int32, config: URL) {
        let wasStopping = statuses[id] == "正在停止"
        running[id] = nil
        runningConnections[id] = nil
        statuses[id] = wasStopping || code == 0 ? "已停止" : "进程已退出（\(code)）"
        logLineRemainders[id] = nil
        try? FileManager.default.removeItem(at: config)
    }

    private func record(_ chunk: String, channel: ChannelConfiguration) {
        if running[channel.id] == nil { return }
        let combined = (logLineRemainders[channel.id] ?? "") + chunk
        var lines = combined.components(separatedBy: "\n")
        logLineRemainders[channel.id] = lines.removeLast()
        for line in lines {
            if statuses[channel.id] != "正在停止" {
                if line.contains("status=connected") { statuses[channel.id] = "已连接" }
                if line.contains("status=connecting") { statuses[channel.id] = "连接中" }
                if line.contains("status=disconnected") { statuses[channel.id] = "正在重连" }
                if line.contains("status=reconnecting") { statuses[channel.id] = "正在重连" }
            }
            var safe = line
            if safe.contains("Received message") {
                safe = "收到一条企微消息。"
            }
            if safe.contains("Duplicate message ignored") {
                safe = "已忽略重复消息。"
            }
            for value in channel.redactedValues {
                safe = safe.replacingOccurrences(of: value, with: "[已隐藏]")
            }
            if safe.contains("Rejected message") {
                safe = "收到一条白名单外的消息，未交给 AI。"
            }
            logs[channel.id] = String(((logs[channel.id] ?? "") + safe + "\n").suffix(12_000))
        }
    }
}

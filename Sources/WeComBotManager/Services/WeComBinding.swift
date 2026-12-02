import Foundation
import Observation

@MainActor
@Observable
final class WeComBinding {
    var authorizationURL: URL?
    var status = "获取二维码后，请在五分钟内完成扫码。"
    var isRunning = false
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var output = ""
    @ObservationIgnored private var onBound: ((String, String) -> Void)?

    func start(onBound: @escaping (String, String) -> Void) {
        guard process == nil else { return }
        let config = BridgeRuntime.directory.appending(path: "channels/binding-\(UUID().uuidString).json")
        let process = BridgeRuntime.command(entry: BridgeRuntime.bridge,
                                            arguments: ["login", "--config", config.path])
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
            Task { @MainActor in self?.receive(String(decoding: data, as: UTF8.self)) }
        }
        process.terminationHandler = { [weak self] process in
            let code = process.terminationStatus
            Task { @MainActor in
                defer { try? FileManager.default.removeItem(at: config) }
                self?.finish(code: code, config: config)
            }
        }
        self.process = process
        self.onBound = onBound
        isRunning = true
        authorizationURL = nil
        output = ""
        status = "正在向企业微信获取二维码…"
        do {
            try process.run()
        } catch {
            handle.readabilityHandler = nil
            self.process = nil
            self.onBound = nil
            isRunning = false
            status = "无法启动扫码程序。可以手动录入已有机器人的凭证。"
        }
    }

    func stop() {
        if let process, process.isRunning {
            process.interrupt()
        }
    }

    private func receive(_ data: String) {
        guard isRunning, authorizationURL == nil else { return }
        output = String((output + data).suffix(32_000))
        guard let line = output.split(separator: "\n", omittingEmptySubsequences: false)
            .dropLast().first(where: { $0.contains("浏览器打开：") }),
              let rawURL = line.components(separatedBy: "浏览器打开：").last,
              let url = URL(string: rawURL.trimmed), url.scheme == "https",
              let host = url.host(), host == "work.weixin.qq.com" || host.hasSuffix(".work.weixin.qq.com")
        else { return }
        authorizationURL = url
        status = "等待企业微信确认…"
    }

    private func finish(code: Int32, config: URL) {
        let callback = onBound
        onBound = nil
        process = nil
        isRunning = false
        authorizationURL = nil
        output = ""
        guard code == 0, let data = try? Data(contentsOf: config),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let bot = (object["bots"] as? [[String: Any]])?.first,
              let botID = bot["botId"] as? String, let secret = bot["secret"] as? String else {
            status = "扫码未完成。可以重试，或手动录入已有机器人的凭证。"
            return
        }
        callback?(botID, secret)
    }
}

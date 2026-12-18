import Foundation
import Observation

struct WeixinCredentials: Decodable {
    let token: String
    let botID: String
    let ownerID: String
    let origin: String
}

@MainActor
@Observable
final class WeixinBinding {
    var qrContent: String?
    var status = "使用手机微信扫描二维码进行绑定。"
    var running = false
    var needsPIN = false

    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: Pipe?
    @ObservationIgnored private var buffer = Data()
    @ObservationIgnored private var onBound: ((WeixinCredentials) -> Void)?
    @ObservationIgnored private var cancelled = false
    @ObservationIgnored private var reportedError = false

    func start(onBound: @escaping (WeixinCredentials) -> Void) {
        guard process == nil else { return }
        guard let entry = Bundle.main.resourceURL?.appending(path: "channels/weixin-login.mjs") else { return }
        let file = BridgeRuntime.directory.appending(path: "channels/weixin-binding-\(UUID().uuidString).json")
        let child = BridgeRuntime.command(entry: entry, arguments: [file.path])
        let output = Pipe()
        let input = Pipe()
        child.standardOutput = output
        child.standardError = FileHandle.nullDevice
        child.standardInput = input
        let readHandle = output.fileHandleForReading
        readHandle.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil; return }
            Task { @MainActor in self?.receive(data) }
        }
        child.terminationHandler = { [weak self] child in
            let code = child.terminationStatus
            Task { @MainActor in
                defer { try? FileManager.default.removeItem(at: file) }
                self?.finish(code: code, file: file)
            }
        }

        self.process = child
        self.input = input
        self.onBound = onBound
        running = true
        cancelled = false
        reportedError = false
        needsPIN = false
        qrContent = nil
        buffer.removeAll()
        status = "正在向微信获取二维码…"
        do {
            try child.run()
        } catch {
            readHandle.readabilityHandler = nil
            process = nil
            self.input = nil
            self.onBound = nil
            running = false
            status = "无法启动微信扫码程序。"
        }
    }

    func submitPIN(_ pin: String) {
        guard needsPIN, let input, pin.range(of: #"^\d{4,12}$"#, options: .regularExpression) != nil else { return }
        needsPIN = false
        status = "正在验证…"
        do {
            try input.fileHandleForWriting.write(contentsOf: Data((pin + "\n").utf8))
        } catch {
            status = "验证码提交失败，请重新扫码。"
            stop()
        }
    }

    func stop() {
        cancelled = true
        onBound = nil
        if let process, process.isRunning { process.interrupt() }
    }

    private func receive(_ data: Data) {
        guard running else { return }
        buffer.append(data)
        if buffer.count > 128_000 {
            buffer.removeAll()
            return
        }
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer.prefix(upTo: newline))
            buffer.removeSubrange(...newline)
            guard let event = (try? JSONSerialization.jsonObject(with: line)) as? [String: String],
                  let value = event["value"] else { continue }
            switch event["type"] {
            case "qr":
                qrContent = value
                needsPIN = false
                status = "请使用手机微信扫码。"
            case "status":
                status = value
            case "error":
                status = value
                reportedError = true
            case "pin":
                needsPIN = true
                status = value
            default:
                break
            }
        }
    }

    private func finish(code: Int32, file: URL) {
        let callback = onBound
        onBound = nil
        process = nil
        input = nil
        running = false
        needsPIN = false
        qrContent = nil
        guard !cancelled else { return }
        if code == 0, let data = try? Data(contentsOf: file),
           let credentials = try? JSONDecoder().decode(WeixinCredentials.self, from: data) {
            callback?(credentials)
        } else if !reportedError {
            status = "微信绑定未完成，请重试。"
        }
    }
}

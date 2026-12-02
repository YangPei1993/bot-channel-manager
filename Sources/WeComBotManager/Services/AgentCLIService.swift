import Foundation

enum AgentCLIService {
    static func prefix(for kind: BackendKind) -> URL {
        BridgeRuntime.directory.appending(path: "agents/\(kind.rawValue)", directoryHint: .isDirectory)
    }

    static func detect(_ option: AgentCLI) async -> DetectedCLI? {
        for path in candidates(for: option) {
            guard let (exitCode, output) = try? await run(path, ["--version"], timeout: 5),
                  exitCode == 0,
                  let version = output.split(whereSeparator: \.isNewline).lazy
                    .map({ String($0).trimmed })
                    .first(where: { $0.range(
                        of: #"^(?:(?:codex-cli|opencode|Claude Code|Gemini CLI|Cursor Agent)\s+)?v?\d+\.\d+\.\d+\b"#,
                        options: [.regularExpression, .caseInsensitive]
                    ) != nil })
            else { continue }

            if option.kind == .cursor && URL(filePath: path).lastPathComponent == "agent" {
                guard let (status, help) = try? await run(path, ["--help"], timeout: 5),
                      status == 0, help.localizedCaseInsensitiveContains("Cursor Agent") else { continue }
            }
            return DetectedCLI(path: path, version: String(version.prefix(90)))
        }
        return nil
    }

    static func install(_ option: AgentCLI) async throws -> DetectedCLI {
        guard let package = option.package else {
            throw WorkspaceError.message("请使用厂商的安装入口。")
        }
        if let current = await detect(option) { return current }
        let npm = BridgeRuntime.node.deletingLastPathComponent().appending(path: "npm")
        let npmPath = FileManager.default.isExecutableFile(atPath: npm.path)
            ? npm.path : try BridgeRuntime.executablePath("npm")
        let location = prefix(for: option.kind)
        try BridgeRuntime.makeDirectory(location)
        let manifest = location.appending(path: "package.json")
        if !FileManager.default.fileExists(atPath: manifest.path) {
            let packageInfo = try JSONSerialization.data(withJSONObject: [
                "name": "bot-channel-agent-\(option.kind.rawValue)", "private": true
            ])
            try BridgeRuntime.savePrivate(packageInfo, to: manifest)
        }
        var arguments = ["install", "--no-audit", "--no-fund", "--loglevel=error",
                         "--registry=https://registry.npmjs.org/"]
        let (_, version) = try await run(npmPath, ["--version"], timeout: 8)
        if let major = Int(version.trimmed.split(separator: ".").first ?? ""), major >= 12,
           let separator = package.lastIndex(of: "@") {
            arguments.append("--allow-scripts=\(package[..<separator])")
        }
        arguments.append(package)
        let (status, _) = try await run(npmPath, arguments, at: location, timeout: 480)
        guard status == 0, let installed = await detect(option) else {
            throw WorkspaceError.message("安装后仍无法执行 CLI，请查看官方安装说明并重试。")
        }
        return installed
    }

    private static func candidates(for option: AgentCLI) -> [String] {
        let files = FileManager.default
        let home = BridgeRuntime.home
        let common = [".local/bin", ".opencode/bin", ".bun/bin", ".volta/bin", ".asdf/shims",
                      ".local/share/mise/shims"].map { home.appending(path: $0) }
        let path = (BridgeRuntime.environment["PATH"] ?? "").split(separator: ":")
            .filter { $0.hasPrefix("/") }.map { URL(filePath: String($0)) }
        let versionManagers = [(".nvm/versions/node", "bin"), (".local/share/fnm/node-versions", "installation/bin")]
        let versioned = versionManagers.flatMap { root, bin -> [URL] in
            let directory = home.appending(path: root)
            return (try? files.contentsOfDirectory(atPath: directory.path))?
                .sorted { $0.compare($1, options: .numeric) == .orderedDescending }
                .map { directory.appending(path: $0).appending(path: bin) } ?? []
        }
        let managed = prefix(for: option.kind).appending(path: "node_modules/.bin")
        var paths = ([managed] + common + path + versioned).flatMap { directory in
            option.executables.map { directory.appending(path: $0).path }
        }
        if option.kind == .codex {
            paths.insert(BridgeRuntime.defaultCodex.path, at: 0)
        }
        var seen = Set<String>()
        return paths.filter { files.isExecutableFile(atPath: $0) && seen.insert($0).inserted }
    }

    private static func run(_ path: String, _ arguments: [String], at directory: URL? = nil,
                            timeout: TimeInterval) async throws -> (Int32, String) {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = URL(filePath: path)
                process.arguments = arguments
                process.environment = BridgeRuntime.environment
                process.currentDirectoryURL = directory ?? BridgeRuntime.home
                process.standardInput = FileHandle.nullDevice
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                    let stop = DispatchWorkItem { if process.isRunning { process.terminate() } }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: stop)
                    var tail = Data()
                    while true {
                        let chunk = pipe.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        tail.append(chunk)
                        if tail.count > 32_768 { tail = Data(tail.suffix(32_768)) }
                    }
                    process.waitUntilExit()
                    stop.cancel()
                    continuation.resume(returning: (process.terminationStatus, String(decoding: tail, as: UTF8.self)))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

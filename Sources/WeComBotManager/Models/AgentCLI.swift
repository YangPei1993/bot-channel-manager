import Foundation

struct AgentCLI: Identifiable, Sendable {
    let kind: BackendKind
    let executables: [String]
    let package: String?
    let guide: URL
    let setupArguments: String
    let mode: String

    var id: BackendKind { kind }

    static let supported: [Self] = [
        Self(kind: .codex, executables: ["codex"], package: "@openai/codex@0.173.0",
             guide: URL(string: "https://developers.openai.com/codex/cli")!, setupArguments: "login", mode: "按渠道配置"),
        Self(kind: .claude, executables: ["claude"], package: "@anthropic-ai/claude-code@2.1.334",
             guide: URL(string: "https://code.claude.com/docs/en/setup")!, setupArguments: "auth login", mode: "计划模式"),
        Self(kind: .gemini, executables: ["gemini"], package: "@google/gemini-cli@0.71.1",
             guide: URL(string: "https://geminicli.com/docs/get-started/installation/")!, setupArguments: "", mode: "计划模式"),
        Self(kind: .opencode, executables: ["opencode", "opencode2"], package: "@opencode/cli@2.4.3",
             guide: URL(string: "https://opencode.ai/docs/")!, setupArguments: "auth login", mode: "Plan 智能体"),
        Self(kind: .cursor, executables: ["cursor-agent", "agent"], package: nil,
             guide: URL(string: "https://cursor.com/cli")!, setupArguments: "login", mode: "Ask 模式")
    ]

    static func option(for kind: BackendKind) -> Self? {
        supported.first { $0.kind == kind }
    }

    func setupCommand(executable: String? = nil) -> String {
        let name = executable.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            ?? executables[0]
        return setupArguments.isEmpty ? name : "\(name) \(setupArguments)"
    }
}

struct DetectedCLI: Sendable {
    let path: String
    let version: String
}

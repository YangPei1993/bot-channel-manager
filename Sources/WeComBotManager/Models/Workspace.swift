import Foundation

enum BackendKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case openMausBot, codex, claude, gemini, opencode, cursor, custom

    var id: Self { self }

    var title: String {
        switch self {
        case .openMausBot: "OpenMausBot"
        case .codex: "Codex"
        case .claude: "Claude Code"
        case .gemini: "Gemini CLI"
        case .opencode: "OpenCode"
        case .cursor: "Cursor Agent"
        case .custom: "自定义 CLI"
        }
    }

    var icon: String {
        switch self {
        case .openMausBot: "bubble.left.and.bubble.right"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .claude: "asterisk"
        case .gemini: "sparkles"
        case .opencode: "chevron.left.forwardslash.chevron.right"
        case .cursor: "cursorarrow"
        case .custom: "terminal"
        }
    }
}

enum TargetType: String, Codable, CaseIterable, Identifiable {
    case name, bot, room

    var id: Self { self }

    var title: String {
        switch self {
        case .name: "名称"
        case .bot: "机器人 ID"
        case .room: "频道 ID"
        }
    }
}

enum InputMode: String, Codable, CaseIterable, Identifiable {
    case stdin, arg

    var id: Self { self }
    var title: String { self == .stdin ? "标准输入" : "命令参数" }
}

struct BotProfile: Codable, Identifiable {
    var id = UUID()
    var name: String
    var kind: BackendKind
    var target = ""
    var targetType = TargetType.name
    var executable = ""
    var arguments = ""
    var inputMode = InputMode.stdin
    var workingDirectory = ""
}

enum ChannelPlatform: String, Codable, CaseIterable, Identifiable {
    case wecom, weixin, feishu, telegram, slack

    var id: Self { self }

    var title: String {
        switch self {
        case .wecom: "企业微信"
        case .weixin: "个人微信"
        case .feishu: "飞书"
        case .telegram: "Telegram"
        case .slack: "Slack"
        }
    }

    var icon: String {
        switch self {
        case .wecom: "bubble.left.and.bubble.right"
        case .weixin: "bubble.left.and.bubble.right"
        case .feishu: "paperplane"
        case .telegram: "paperplane.circle"
        case .slack: "number"
        }
    }

    var userExample: String {
        switch self {
        case .wecom: "企微用户 ID"
        case .weixin: "微信 iLink 用户 ID"
        case .feishu: "飞书用户 Open ID"
        case .telegram: "Telegram 数字用户 ID"
        case .slack: "Slack 成员 ID"
        }
    }

    var setupGuide: URL {
        let address: String
        switch self {
        case .wecom: address = "https://github.com/WecomTeam/aibot-node-sdk"
        case .weixin: address = "https://github.com/Tencent/openclaw-weixin/blob/main/README.zh_CN.md"
        case .feishu: address = "https://open.feishu.cn/document/server-docs/event-subscription-guide/event-subscription-configure-/encrypt-key-encryption-configuration-case"
        case .telegram: address = "https://core.telegram.org/bots/tutorial"
        case .slack: address = "https://docs.slack.dev/apis/events-api/using-socket-mode/"
        }
        return URL(string: address)!
    }
}

enum ChannelAccess: String, Codable, CaseIterable, Identifiable {
    case everyone, allowlist, disabled

    var id: Self { self }

    var title: String {
        switch self {
        case .everyone: "允许所有用户"
        case .allowlist: "仅允许指定用户"
        case .disabled: "禁止调用 AI"
        }
    }
}

enum CodexSandbox: String, Codable, CaseIterable, Identifiable {
    case readOnly = "read-only"
    case fullAccess = "danger-full-access"

    var id: Self { self }
    var title: String { self == .readOnly ? "只读沙箱" : "完整访问" }
}

struct ChannelConfiguration: Codable, Identifiable {
    static let defaultDisabledReply = "当前机器人已暂停 AI 回复，请稍后再试。"

    var id = UUID()
    var name: String
    var profileID: UUID?
    var botID = ""
    var secret = ""
    var appToken: String?
    var weixinBaseURL: String?
    var weixinOwnerID: String?
    var allowedUsers = ""
    var disabledReply: String?
    var sessionExpiryHours: Double?
    var promptMarkdown: String?
    private var requestRecording: Bool?
    private var replyStreaming: Bool?
    private var codexSandboxMode: CodexSandbox?
    private var platformValue: ChannelPlatform?
    private var accessValue: ChannelAccess?

    private enum CodingKeys: String, CodingKey {
        case id, name, profileID, botID, secret, appToken, weixinBaseURL, weixinOwnerID, allowedUsers, disabledReply, sessionExpiryHours
        case promptMarkdown, requestRecording, replyStreaming, codexSandboxMode
        case platformValue = "platform"
        case accessValue = "access"
    }

    init(name: String, profileID: UUID?, platform: ChannelPlatform = .wecom) {
        self.name = name
        self.profileID = profileID
        self.platformValue = platform
    }

    var platform: ChannelPlatform { platformValue ?? .wecom }

    var access: ChannelAccess {
        get { accessValue ?? .allowlist }
        set { accessValue = newValue }
    }

    var disabledReplyDraft: String {
        get { disabledReply ?? "" }
        set { disabledReply = newValue.isEmpty ? nil : newValue }
    }

    var expiryHours: Double {
        get { sessionExpiryHours ?? 24 }
        set { sessionExpiryHours = newValue }
    }

    var promptMarkdownText: String {
        get { promptMarkdown ?? "" }
        set { promptMarkdown = newValue.isEmpty ? nil : newValue }
    }

    var recordsRequests: Bool {
        get { requestRecording ?? true }
        set { requestRecording = newValue }
    }

    var streamsReplies: Bool {
        get { replyStreaming ?? false }
        set { replyStreaming = newValue }
    }

    var codexSandbox: CodexSandbox {
        get { codexSandboxMode ?? .readOnly }
        set { codexSandboxMode = newValue }
    }

    var hasCredential: Bool {
        guard !secret.trimmed.isEmpty else { return false }
        switch platform {
        case .wecom, .weixin, .feishu: return !botID.trimmed.isEmpty
        case .telegram: return true
        case .slack: return !(appToken ?? "").trimmed.isEmpty
        }
    }

    var connectionKey: String {
        let key: String
        switch platform {
        case .wecom, .weixin, .feishu: key = botID.trimmed
        case .telegram: key = secret.trimmed.components(separatedBy: ":").first ?? ""
        case .slack: key = secret.trimmed
        }
        return "\(platform.rawValue):\(key)"
    }

    var redactedValues: [String] {
        [secret.trimmed, botID.trimmed, (appToken ?? "").trimmed].filter { !$0.isEmpty }
    }

    var users: [String] {
        allowedUsers.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == "，" })
            .filter { $0 != "*" }
            .map(String.init)
    }

    var allowedUsersForWeCom: [String] {
        switch access {
        case .everyone: ["*"]
        case .allowlist: users
        case .disabled: []
        }
    }
}

struct Workspace: Codable {
    var profiles: [BotProfile]
    var channels: [ChannelConfiguration]

    static var initial: Self {
        let openMausBot = BotProfile(name: "OpenMausBot", kind: .openMausBot, target: "MausBot")
        let codex = BotProfile(name: "Codex", kind: .codex, executable: BridgeRuntime.defaultCodex.path)
        return Self(profiles: [openMausBot, codex],
                    channels: [ChannelConfiguration(name: "企业微信", profileID: openMausBot.id)])
    }
}

struct OpenMausTarget: Identifiable {
    let id: String
    let name: String
    let type: TargetType
}

enum WorkspaceError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let message): message
        }
    }
}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}

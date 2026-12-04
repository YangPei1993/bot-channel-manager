import Foundation

enum RequestBackendStatus: String, Sendable {
    case queued, running, success, failed, timeout, interrupted, reset, blocked, paused, busy, skipped
    case attachmentFailed = "attachment_failed"

    var title: String {
        switch self {
        case .queued: "等待执行"
        case .running: "执行中"
        case .success: "执行成功"
        case .failed: "执行失败"
        case .timeout: "执行超时"
        case .interrupted: "已中断"
        case .reset: "重开会话"
        case .blocked: "白名单拦截"
        case .paused: "AI 已暂停"
        case .busy: "队列已满"
        case .skipped: "未调用"
        case .attachmentFailed: "附件读取失败"
        }
    }
}

enum RequestDeliveryStatus: String, Sendable {
    case none, pending, submitted, sent, failed, interrupted

    var title: String {
        switch self {
        case .none: "未发送"
        case .pending: "发送中"
        case .submitted: "已提交企微连接"
        case .sent: "已发送"
        case .failed: "发送失败"
        case .interrupted: "发送已中断"
        }
    }
}

enum RequestResultFilter: String, CaseIterable, Identifiable, Sendable {
    case all, success, backendFailure, deliveryFailure, active

    var id: Self { self }

    var title: String {
        switch self {
        case .all: "全部结果"
        case .success: "执行成功"
        case .backendFailure: "执行失败或超时"
        case .deliveryFailure: "回复发送失败"
        case .active: "等待或处理中"
        }
    }
}

enum RequestLogPeriod: Int, CaseIterable, Identifiable, Sendable {
    case day = 1, week = 7, month = 30

    var id: Self { self }

    var title: String {
        self == .day ? "最近 24 小时" : "最近 \(rawValue) 天"
    }
}

enum RequestLogMode: String, CaseIterable, Identifiable, Sendable {
    case sessions, requests

    var id: Self { self }
    var title: String { self == .sessions ? "按会话" : "按请求" }
}

struct RequestSessionKey: Hashable, Sendable {
    let channelID: String
    let sessionID: String
}

struct RequestLogFilter: Equatable, Sendable {
    var mode = RequestLogMode.sessions
    var period = RequestLogPeriod.day
    var result = RequestResultFilter.all
    var channelID = ""
    var session: RequestSessionKey?
    var search = ""
    var page = 0
}

struct RequestLogEntry: Identifiable, Sendable {
    let id: String
    let channelID: String
    let channelName: String
    let platform: String
    let backendName: String
    let userID: String
    let chatID: String
    let sessionID: String?
    let receivedAt: Date
    let input: String?
    let attachmentNames: [String]
    let reply: String?
    let backend: RequestBackendStatus
    let delivery: RequestDeliveryStatus
    let durationMs: Int?

    var sessionKey: RequestSessionKey? {
        guard let sessionID, !sessionID.isEmpty else { return nil }
        return RequestSessionKey(channelID: channelID, sessionID: sessionID)
    }
}

struct RequestSessionSummary: Identifiable, Sendable {
    let id: RequestSessionKey
    let channelName: String
    let platform: String
    let backendName: String
    let chatID: String
    let preview: String?
    let firstActivity: Date
    let lastActivity: Date
    let total: Int
    let succeeded: Int
    let failed: Int
    let deliveryFailed: Int

    var title: String {
        let headline = preview?.trimmed.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return headline.isEmpty ? "会话 " + id.sessionID.prefix(8) : headline
    }
}

struct RequestSessionPage: Sendable {
    var requests: [RequestLogEntry] = []
    var hasNextPage = false
}

struct RequestLogChannel: Identifiable, Sendable {
    let id: String
    let name: String
}

struct RequestLogPage: Sendable {
    var requests: [RequestLogEntry] = []
    var sessions: [RequestSessionSummary] = []
    var channels: [RequestLogChannel] = []
    var total = 0
    var succeeded = 0
    var failed = 0
    var deliveryFailed = 0
    var hasNextPage = false
}

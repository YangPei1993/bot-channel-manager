import Foundation
import SQLite3
import Testing
@testable import WeComBotManager

@Test func sessionFiltersKeepWholeTranscriptAndIsolateEachChannel() async throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let milliseconds = Int64(now.timeIntervalSince1970 * 1000)
    let fixture = try RequestLogFixture(rows: """
        ('p1','a','same',\(milliseconds - 2 * 86_400_000),'早期消息','回复一','success','sent'),
        ('p2','a','same',\(milliseconds - 1000),'搜索词','回复二','timeout','sent'),
        ('i2','a','same',\(milliseconds - 1000),'同一毫秒收到','回复五','success','sent'),
        ('p0','a','same',\(milliseconds - 31 * 86_400_000),'已过期','过期回复','success','sent'),
        ('p3','a','new',\(milliseconds - 700),'/new','已重开','reset','sent'),
        ('p4','a','new',\(milliseconds - 600),'新会话','回复三','success','failed'),
        ('p5','b','same',\(milliseconds - 500),'其他渠道','回复四','success','sent'),
        ('p6','a',NULL,\(milliseconds - 300),NULL,'白名单提示','blocked','sent')
        """)
    defer { fixture.cleanUp() }
    let reader = RequestLogReader(path: fixture.file)

    let initial = try await reader.read(RequestLogFilter(), now: now)
    #expect(initial.sessions.map(\.id.sessionID) == ["same", "new", "same"])
    #expect(initial.sessions.map(\.id.channelID) == ["b", "a", "a"])
    #expect(initial.sessions.map(\.title) == ["其他渠道", "新会话", "早期消息"])
    #expect(initial.sessions.map(\.total) == [1, 2, 3])
    #expect(initial.sessions.map(\.deliveryFailed) == [0, 1, 0])

    let filtered = try await reader.read(RequestLogFilter(result: .backendFailure, search: "搜索词"), now: now)
    let conversation = try #require(filtered.sessions.first)
    #expect(filtered.sessions.count == 1)
    #expect(conversation.id == RequestSessionKey(channelID: "a", sessionID: "same"))
    #expect(conversation.succeeded == 2)
    #expect(conversation.failed == 1)
    let timeline = try await reader.readSession(conversation.id, page: 0, now: now)
    #expect(timeline.requests.map(\.id) == ["p1", "p2", "i2"])
    #expect(timeline.requests.map(\.reply) == ["回复一", "回复二", "回复五"])

    let requests = try await reader.read(RequestLogFilter(mode: .requests), now: now)
    #expect(requests.requests.count == 6)
    #expect(requests.requests.first?.backend == .blocked)
    #expect(requests.requests.first?.sessionKey == nil)
}

@Test func timelinePagesStayInChronologicalOrder() async throws {
    let now = Date(timeIntervalSince1970: 2_000_000_000)
    let milliseconds = Int64(now.timeIntervalSince1970 * 1000)
    let rows = (1...35).reversed().map { turn in
        "('p\(turn)','a','same',\(milliseconds - 1000 + Int64(turn)),'问题','回答','success','sent')"
    }
    let fixture = try RequestLogFixture(rows: rows.joined(separator: ","))
    defer { fixture.cleanUp() }
    let reader = RequestLogReader(path: fixture.file)
    let key = RequestSessionKey(channelID: "a", sessionID: "same")
    let first = try await reader.readSession(key, page: 0, now: now)
    let next = try await reader.readSession(key, page: 1, now: now)
    #expect(first.requests.map(\.id) == (1...30).map { "p\($0)" })
    #expect(first.hasNextPage)
    #expect(next.requests.map(\.id) == (31...35).map { "p\($0)" })
    #expect(!next.hasNextPage)
}

private struct RequestLogFixture {
    let file: URL

    init(rows: String) throws {
        file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite")
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        let opened = sqlite3_open(file.path, &db)
        let initialized = sqlite3_exec(db, """
        CREATE TABLE requests (
            id TEXT PRIMARY KEY, channel_id TEXT, channel_name TEXT DEFAULT '测试渠道',
            platform TEXT DEFAULT 'wecom', backend_name TEXT DEFAULT 'Codex',
            user_id TEXT DEFAULT '用户', chat_id TEXT DEFAULT '原群聊',
            session_id TEXT, received_at INTEGER,
            input TEXT, attachments TEXT DEFAULT '[]', reply TEXT,
            backend_status TEXT, delivery_status TEXT, backend_duration_ms INTEGER
        );
        INSERT INTO requests (id, channel_id, session_id, received_at, input, reply, backend_status, delivery_status)
        VALUES \(rows);
        """, nil, nil, nil)
        guard opened == SQLITE_OK, initialized == SQLITE_OK else {
            cleanUp()
            throw FixtureError.database
        }
    }

    func cleanUp() {
        try? FileManager.default.removeItem(at: file)
    }

    private enum FixtureError: Error {
        case database
    }
}

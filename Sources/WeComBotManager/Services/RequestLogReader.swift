import Foundation
import SQLite3

actor RequestLogReader {
    private let path: URL
    private let pageSize = 60
    private let timelineSize = 30

    init(path: URL) {
        self.path = path
    }

    func read(_ filter: RequestLogFilter, now: Date = .now) throws -> RequestLogPage {
        try withDatabase { database in
            var page = RequestLogPage()
            try query(database, """
            SELECT channel_id, channel_name, max(received_at) AS latest FROM requests
            GROUP BY channel_id ORDER BY latest DESC
            """) { row in
                page.channels.append(RequestLogChannel(id: row.text(0), name: row.text(1)))
            }

            let start = cutoff(filter.period, now: now)
            let search = filter.search.trimmed
            let channel = filter.session?.channelID ?? filter.channelID
            let session = filter.session?.sessionID ?? ""
            let scope = """
            received_at >= ? AND (? = '' OR channel_id = ?) AND (? = '' OR session_id = ?)
            AND (? = '' OR instr(lower(coalesce(input, '') || char(10) || coalesce(reply, '') ||
              char(10) || user_id || char(10) || chat_id || char(10) || channel_name ||
              char(10) || backend_name || char(10) || attachments || char(10) || coalesce(session_id, '')), lower(?)) > 0)
            """
            let arguments: [Parameter] = [.number(start), .text(channel), .text(channel),
                                          .text(session), .text(session), .text(search), .text(search)]
            let outcome = condition(for: filter.result)
            let offset = filter.page * pageSize

            switch filter.mode {
            case .sessions:
                let retentionStart = cutoff(.month, now: now)
                try query(database, """
                WITH matching AS (
                    SELECT DISTINCT channel_id, session_id FROM requests
                    WHERE \(scope)\(outcome) AND session_id <> ''
                ), grouped AS (
                    SELECT r.channel_id, r.session_id, min(r.received_at) AS first_activity,
                           max(r.received_at) AS last_activity, count(*) AS total,
                           sum(r.backend_status = 'success') AS succeeded,
                           sum(r.backend_status IN ('failed', 'timeout')) AS failed,
                           sum(r.delivery_status = 'failed') AS delivery_failed
                    FROM matching m JOIN requests r
                      ON r.channel_id = m.channel_id AND r.session_id = m.session_id
                    WHERE r.received_at >= ?
                    GROUP BY r.channel_id, r.session_id
                    ORDER BY last_activity DESC, r.channel_id, r.session_id
                    LIMIT ? OFFSET ?
                )
                SELECT g.channel_id, g.session_id, latest.channel_name, latest.platform, latest.backend_name,
                       latest.chat_id, (
                           SELECT substr(earlier.input, 1, 160) FROM requests earlier
                           WHERE earlier.channel_id = g.channel_id AND earlier.session_id = g.session_id
                             AND earlier.received_at >= g.first_activity AND earlier.backend_status <> 'reset'
                             AND length(trim(earlier.input)) > 0
                           ORDER BY earlier.received_at, earlier.rowid LIMIT 1
                       ), g.first_activity, g.last_activity, g.total, g.succeeded, g.failed, g.delivery_failed
                FROM grouped g JOIN requests latest ON latest.id = (
                    SELECT id FROM requests
                    WHERE channel_id = g.channel_id AND session_id = g.session_id AND received_at = g.last_activity
                    ORDER BY rowid DESC LIMIT 1
                )
                ORDER BY g.last_activity DESC, g.channel_id, g.session_id
                """, arguments + [.number(retentionStart), .number(Int64(pageSize + 1)), .number(Int64(offset))]) { row in
                    page.sessions.append(RequestSessionSummary(
                        id: RequestSessionKey(channelID: row.text(0), sessionID: row.text(1)),
                        channelName: row.text(2), platform: row.text(3), backendName: row.text(4),
                        chatID: row.text(5), preview: row.optionalText(6),
                        firstActivity: row.date(7), lastActivity: row.date(8),
                        total: row.integer(9), succeeded: row.integer(10), failed: row.integer(11),
                        deliveryFailed: row.integer(12)
                    ))
                }
                if page.sessions.count > pageSize {
                    page.sessions.removeLast()
                    page.hasNextPage = true
                }
            case .requests:
                try query(database, """
                SELECT count(*), sum(backend_status = 'success'), sum(backend_status IN ('failed', 'timeout')),
                       sum(delivery_status = 'failed') FROM requests WHERE \(scope)
                """, arguments) { row in
                    page.total = row.integer(0)
                    page.succeeded = row.integer(1)
                    page.failed = row.integer(2)
                    page.deliveryFailed = row.integer(3)
                }
                let entries = try readEntries(database, where: scope + outcome, order: "received_at DESC, id DESC",
                                              arguments: arguments, limit: pageSize, offset: offset)
                page.requests = entries.requests
                page.hasNextPage = entries.hasNextPage
            }
            return page
        } ?? RequestLogPage()
    }

    func readSession(_ key: RequestSessionKey, page: Int, now: Date = .now) throws -> RequestSessionPage {
        try withDatabase { database in
            try readEntries(database, where: "channel_id = ? AND session_id = ? AND received_at >= ?",
                            order: "received_at ASC, rowid ASC",
                            arguments: [.text(key.channelID), .text(key.sessionID), .number(cutoff(.month, now: now))],
                            limit: timelineSize, offset: page * timelineSize)
        } ?? RequestSessionPage()
    }

    private func cutoff(_ period: RequestLogPeriod, now: Date) -> Int64 {
        Int64((now.timeIntervalSince1970 - Double(period.rawValue * 86_400)) * 1000)
    }

    private func condition(for outcome: RequestResultFilter) -> String {
        switch outcome {
        case .all: ""
        case .success: " AND backend_status = 'success'"
        case .backendFailure: " AND backend_status IN ('failed', 'timeout')"
        case .deliveryFailure: " AND delivery_status = 'failed'"
        case .active: " AND (backend_status IN ('queued', 'running') OR delivery_status = 'pending')"
        }
    }

    private func readEntries(_ database: OpaquePointer, where scope: String, order: String,
                             arguments: [Parameter], limit: Int, offset: Int) throws -> RequestSessionPage {
        var page = RequestSessionPage()
        try query(database, """
        SELECT id, channel_id, channel_name, platform, backend_name, user_id, chat_id, session_id, received_at,
               input, attachments, reply, backend_status, delivery_status, backend_duration_ms
        FROM requests WHERE \(scope)
        ORDER BY \(order) LIMIT ? OFFSET ?
        """, arguments + [.number(Int64(limit + 1)), .number(Int64(offset))]) { row in
            if page.requests.count == limit {
                page.hasNextPage = true
                return
            }
            page.requests.append(RequestLogEntry(
                id: row.text(0), channelID: row.text(1), channelName: row.text(2), platform: row.text(3),
                backendName: row.text(4), userID: row.text(5), chatID: row.text(6), sessionID: row.optionalText(7),
                receivedAt: row.date(8), input: row.optionalText(9),
                attachmentNames: (try? JSONDecoder().decode([String].self, from: Data(row.text(10).utf8))) ?? [],
                reply: row.optionalText(11), backend: RequestBackendStatus(rawValue: row.text(12)) ?? .skipped,
                delivery: RequestDeliveryStatus(rawValue: row.text(13)) ?? .none,
                durationMs: sqlite3_column_type(row.statement, 14) == SQLITE_NULL ? nil : row.integer(14)
            ))
        }
        return page
    }

    private func withDatabase<Result>(_ read: (OpaquePointer) throws -> Result) throws -> Result? {
        guard FileManager.default.fileExists(atPath: path.path) else { return nil }
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        // 渠道退出后 WAL 辅助文件可能已清除，SQLite 需要重建它们才能读取历史。
        guard sqlite3_open_v2(path.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let database else {
            throw ReadError.database
        }
        sqlite3_busy_timeout(database, 1000)
        guard sqlite3_exec(database, "PRAGMA query_only = ON; BEGIN", nil, nil, nil) == SQLITE_OK else {
            throw ReadError.database
        }
        defer { sqlite3_exec(database, "ROLLBACK", nil, nil, nil) }
        return try read(database)
    }

    private enum Parameter {
        case text(String), number(Int64)
    }

    private enum ReadError: Error {
        case database
    }

    private struct Row {
        let statement: OpaquePointer

        func optionalText(_ column: Int32) -> String? {
            guard let pointer = sqlite3_column_text(statement, column) else { return nil }
            let bytes = UnsafeBufferPointer(start: pointer, count: Int(sqlite3_column_bytes(statement, column)))
            return String(decoding: bytes, as: UTF8.self)
        }

        func text(_ column: Int32) -> String { optionalText(column) ?? "" }
        func integer(_ column: Int32) -> Int { Int(sqlite3_column_int64(statement, column)) }
        func date(_ column: Int32) -> Date { Date(timeIntervalSince1970: Double(integer(column)) / 1000) }
    }

    private func query(_ database: OpaquePointer, _ sql: String, _ parameters: [Parameter] = [],
                       each: (Row) -> Void) throws {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw ReadError.database
        }
        for (index, parameter) in parameters.enumerated() {
            let key = Int32(index + 1)
            let result: Int32
            switch parameter {
            case .number(let value): result = sqlite3_bind_int64(statement, key, value)
            case .text(let value):
                result = sqlite3_bind_text(statement, key, value, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
            }
            guard result == SQLITE_OK else { throw ReadError.database }
        }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            each(Row(statement: statement))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw ReadError.database }
    }
}

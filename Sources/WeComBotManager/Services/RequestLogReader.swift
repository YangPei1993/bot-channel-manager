import Foundation
import SQLite3

actor RequestLogReader {
    private let path: URL
    private let pageSize = 60

    init(path: URL) {
        self.path = path
    }

    func read(_ filter: RequestLogFilter, now: Date = .now) throws -> RequestLogPage {
        guard FileManager.default.fileExists(atPath: path.path) else { return RequestLogPage() }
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

        var page = RequestLogPage()
        try query(database, """
        SELECT channel_id, channel_name, max(received_at) AS latest FROM requests
        GROUP BY channel_id ORDER BY latest DESC
        """) { row in
            page.channels.append(RequestLogChannel(id: row.text(0), name: row.text(1)))
        }

        let start = Int64((now.timeIntervalSince1970 - Double(filter.period.rawValue * 86_400)) * 1000)
        let search = filter.search.trimmed
        let scope = """
        received_at >= ? AND (? = '' OR channel_id = ?) AND (? = '' OR session_id = ?)
        AND (? = '' OR instr(lower(coalesce(input, '') || char(10) || coalesce(reply, '') ||
          char(10) || user_id || char(10) || chat_id || char(10) || channel_name ||
          char(10) || backend_name || char(10) || attachments), lower(?)) > 0)
        """
        let arguments: [Parameter] = [.number(start), .text(filter.channelID), .text(filter.channelID),
                                      .text(filter.sessionID), .text(filter.sessionID), .text(search), .text(search)]

        try query(database, """
        SELECT count(*), sum(backend_status = 'success'), sum(backend_status IN ('failed', 'timeout')),
               sum(delivery_status = 'failed') FROM requests WHERE \(scope)
        """, arguments) { row in
            page.total = row.integer(0)
            page.succeeded = row.integer(1)
            page.failed = row.integer(2)
            page.deliveryFailed = row.integer(3)
        }

        let outcome: String
        switch filter.result {
        case .all: outcome = ""
        case .success: outcome = " AND backend_status = 'success'"
        case .backendFailure: outcome = " AND backend_status IN ('failed', 'timeout')"
        case .deliveryFailure: outcome = " AND delivery_status = 'failed'"
        case .active: outcome = " AND (backend_status IN ('queued', 'running') OR delivery_status = 'pending')"
        }
        try query(database, """
        SELECT id, channel_name, platform, backend_name, user_id, chat_id, session_id, received_at,
               input, attachments, reply, backend_status, delivery_status, backend_duration_ms
        FROM requests WHERE \(scope)\(outcome)
        ORDER BY received_at DESC, id DESC LIMIT ? OFFSET ?
        """, arguments + [.number(Int64(pageSize + 1)), .number(Int64(filter.page * pageSize))]) { row in
            if page.requests.count == pageSize {
                page.hasNextPage = true
                return
            }
            page.requests.append(RequestLogEntry(
                id: row.text(0), channelName: row.text(1), platform: row.text(2), backendName: row.text(3),
                userID: row.text(4), chatID: row.text(5), sessionID: row.optionalText(6),
                receivedAt: Date(timeIntervalSince1970: Double(row.integer(7)) / 1000),
                input: row.optionalText(8),
                attachmentNames: (try? JSONDecoder().decode([String].self, from: Data(row.text(9).utf8))) ?? [],
                reply: row.optionalText(10), backend: RequestBackendStatus(rawValue: row.text(11)) ?? .skipped,
                delivery: RequestDeliveryStatus(rawValue: row.text(12)) ?? .none,
                durationMs: sqlite3_column_type(row.statement, 13) == SQLITE_NULL ? nil : row.integer(13)
            ))
        }
        return page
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

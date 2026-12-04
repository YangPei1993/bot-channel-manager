import SwiftUI

struct RequestSessionRow: View {
    let summary: RequestSessionSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: summary.title)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(2)
            Text("\(summary.channelName) · \(summary.backendName)")
                .lineLimit(1)
            Text("\(summary.lastActivity.formatted(date: .numeric, time: .shortened)) · \(summary.total) 条")
                .monospacedDigit()
            if summary.failed > 0 || summary.deliveryFailed > 0 {
                Text("执行失败 \(summary.failed) · 发送失败 \(summary.deliveryFailed)")
                    .monospacedDigit()
            }
        }
        .font(.caption)
        .foregroundStyle(.primary)
        .padding(.vertical, 5)
    }
}

struct RequestSessionView: View {
    let summary: RequestSessionSummary
    let reader: RequestLogReader

    @State private var timeline = RequestSessionPage()
    @State private var page = 0
    @State private var loadFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(16)
            Divider()
            if loadFailed {
                Label("无法读取会话消息", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(timeline.requests) { entry in
                        turn(entry)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(page)
            if page > 0 || timeline.hasNextPage {
                Divider()
                HStack {
                    Button("前一页") { page -= 1 }
                        .disabled(page == 0)
                    Text("会话消息第 \(page + 1) 页")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("后一页") { page += 1 }
                        .disabled(!timeline.hasNextPage)
                }
                .frame(maxWidth: .infinity)
                .padding(8)
            }
        }
        .task(id: page) {
            let current = page
            while !Task.isCancelled {
                do {
                    let result = try await reader.readSession(summary.id, page: current)
                    guard !Task.isCancelled, page == current else { return }
                    timeline = result
                    loadFailed = false
                } catch {
                    guard !Task.isCancelled, page == current else { return }
                    loadFailed = true
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: summary.title)
                .font(.headline)
                .lineLimit(2)
                .accessibilityAddTraits(.isHeader)
            Text("\(ChannelPlatform(rawValue: summary.platform)?.title ?? summary.platform) · \(summary.channelName) · \(summary.backendName)")
                .font(.caption)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("开始 \(summary.firstActivity.formatted(date: .numeric, time: .shortened))")
                Text("最近活动 \(summary.lastActivity.formatted(date: .numeric, time: .shortened))")
            }
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: 14) {
                metric("收到", summary.total, .primary)
                metric("执行成功", summary.succeeded, .green)
                metric("执行失败", summary.failed, .orange)
                    .help("包含执行超时")
                metric("发送失败", summary.deliveryFailed, .red)
            }
            DisclosureGroup("会话标识") {
                VStack(alignment: .leading, spacing: 3) {
                    Text("聊天 \(summary.chatID)")
                    Text("会话 \(summary.id.sessionID)")
                }
                .textSelection(.enabled)
                .foregroundStyle(.secondary)
            }
            .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func turn(_ entry: RequestLogEntry) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(entry.receivedAt.formatted(date: .abbreviated, time: .standard))
                .font(.caption.monospacedDigit())
                .fontWeight(.semibold)
                .accessibilityAddTraits(.isHeader)
            Text("用户 \(entry.userID)")
                .textSelection(.enabled)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(entry.backend.title) · \(entry.delivery.title)")
                .font(.caption)
                .foregroundStyle(.secondary)
            RequestExchange(entry: entry)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Divider() }
    }

    private func metric(_ title: String, _ count: Int, _ tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(count.formatted()).font(.headline.monospacedDigit()).foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }
}

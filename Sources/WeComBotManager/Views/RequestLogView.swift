import SwiftUI

struct RequestLogView: View {
    @State private var reader = RequestLogReader(path: BridgeRuntime.requestLog)
    @State private var filter = RequestLogFilter()
    @State private var snapshot = RequestLogPage()
    @State private var selection: String?
    @State private var sessionSelection: RequestSessionKey?
    @State private var loadFailed = false

    private var selectedRequest: RequestLogEntry? {
        snapshot.requests.first { $0.id == selection }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if loadFailed {
                Label("无法读取本机请求记录。", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
                    .padding(10)
            }
            if filter.mode == .sessions && !snapshot.sessions.isEmpty {
                sessionPanel
            } else if filter.mode == .requests && !snapshot.requests.isEmpty {
                HSplitView {
                    requestList
                        .frame(minWidth: 205, idealWidth: 255)
                    if let selectedRequest {
                        RequestLogDetail(entry: selectedRequest, focusedSession: filter.session, focus: showSession)
                            .frame(minWidth: 285, maxWidth: .infinity)
                    } else {
                        ContentUnavailableView("选择请求", systemImage: "text.bubble")
                            .frame(minWidth: 285, maxWidth: .infinity)
                    }
                }
            } else {
                ContentUnavailableView(
                    filter.mode == .sessions ? "暂无会话记录" : "暂无请求记录",
                    systemImage: "text.bubble",
                    description: Text(filter.mode == .sessions
                        ? "未关联会话的消息可以在「按请求」中查看。"
                        : "当前筛选条件下没有匹配的消息。")
                )
                .frame(maxHeight: .infinity)
            }
            if filter.page > 0 || snapshot.hasNextPage {
                pagination
            }
        }
        .task(id: filter) {
            let current = filter
            try? await Task.sleep(for: .milliseconds(180))
            while !Task.isCancelled {
                await refresh(current)
                if current.page > 0 { break }
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("请求记录")
                        .font(.title2.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("本机保存最近 30 天的消息和回复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    let current = filter
                    Task { await refresh(current) }
                } label: {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }

            Picker("查看方式", selection: resettingPage(\.mode)) {
                ForEach(RequestLogMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()

            if filter.mode == .requests {
                HStack(spacing: 20) {
                    metric("收到", count: snapshot.total, tint: .primary)
                    metric("执行成功", count: snapshot.succeeded, tint: .green)
                    metric("执行失败", count: snapshot.failed, tint: .orange)
                        .help("包含执行超时")
                    metric("发送失败", count: snapshot.deliveryFailed, tint: .red)
                    Spacer(minLength: 0)
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                TextField("搜索内容、用户或聊天", text: resettingPage(\.search))
                    .textFieldStyle(.roundedBorder)
                HStack(spacing: 9) {
                    Picker("渠道", selection: Binding(
                        get: { filter.session?.channelID ?? filter.channelID },
                        set: { channel in
                            filter.session = nil
                            filter.channelID = channel
                            filter.page = 0
                        }
                    )) {
                        Text("全部渠道").tag("")
                        ForEach(snapshot.channels) { channel in
                            Text(channel.name.isEmpty ? "未命名渠道" : channel.name).tag(channel.id)
                        }
                    }
                    Picker("结果", selection: resettingPage(\.result)) {
                        ForEach(RequestResultFilter.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("时间", selection: resettingPage(\.period)) {
                        ForEach(RequestLogPeriod.allCases) { Text($0.title).tag($0) }
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 530, alignment: .leading)

                if filter.session != nil {
                    Button {
                        filter.session = nil
                        filter.page = 0
                    } label: {
                        Label("清除会话筛选", systemImage: "xmark.circle")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var sessionPanel: some View {
        HSplitView {
            List(snapshot.sessions, selection: $sessionSelection) { summary in
                RequestSessionRow(summary: summary)
                    .tag(summary.id)
            }
            .listStyle(.inset)
            .accessibilityLabel("会话列表")
            .frame(minWidth: 205, idealWidth: 255)

            if let summary = snapshot.sessions.first(where: { $0.id == sessionSelection }) {
                RequestSessionView(summary: summary, reader: reader)
                    .id(summary.id)
                    .frame(minWidth: 285, maxWidth: .infinity)
            } else {
                ContentUnavailableView("选择会话", systemImage: "bubble.left.and.bubble.right")
                    .frame(minWidth: 285, maxWidth: .infinity)
            }
        }
    }

    private var requestList: some View {
        List(snapshot.requests, selection: $selection) { entry in
            VStack(alignment: .leading, spacing: 4) {
                Text(entry.input?.trimmed.isEmpty == false ? entry.input ?? "" :
                    entry.attachmentNames.isEmpty ? entry.backend.title : entry.attachmentNames.joined(separator: "、"))
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                Text("\(entry.channelName) · \(entry.backendName)")
                    .lineLimit(1)
                HStack(spacing: 6) {
                    Text(entry.receivedAt, style: .time).monospacedDigit()
                    Text(entry.delivery == .failed ? entry.delivery.title : entry.backend.title)
                        .lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.primary)
            .padding(.vertical, 4)
            .tag(entry.id)
        }
        .listStyle(.inset)
        .accessibilityLabel("请求列表")
    }

    private var pagination: some View {
        HStack {
            Button("上一页") { filter.page -= 1 }
                .disabled(filter.page == 0)
            Text("第 \(filter.page + 1) 页")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("下一页") { filter.page += 1 }
                .disabled(!snapshot.hasNextPage)
        }
        .frame(maxWidth: .infinity)
        .padding(8)
    }

    private func metric(_ title: String, count: Int, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(count.formatted()).font(.title3.monospacedDigit().weight(.semibold)).foregroundStyle(tint)
        }
        .accessibilityElement(children: .combine)
    }

    private func resettingPage<Value>(_ path: WritableKeyPath<RequestLogFilter, Value>) -> Binding<Value> {
        Binding(
            get: { filter[keyPath: path] },
            set: { value in
                filter[keyPath: path] = value
                filter.page = 0
            }
        )
    }

    private func showSession(_ session: RequestSessionKey) {
        sessionSelection = session
        filter.session = session
        filter.mode = .sessions
        filter.page = 0
    }

    private func refresh(_ current: RequestLogFilter) async {
        do {
            let result = try await reader.read(current)
            guard !Task.isCancelled, current == filter else { return }
            snapshot = result
            loadFailed = false
            if !snapshot.requests.contains(where: { $0.id == selection }) {
                selection = snapshot.requests.first?.id
            }
            if !snapshot.sessions.contains(where: { $0.id == sessionSelection }) {
                sessionSelection = snapshot.sessions.first?.id
            }
        } catch {
            if !Task.isCancelled, current == filter { loadFailed = true }
        }
    }
}

private struct RequestLogDetail: View {
    let entry: RequestLogEntry
    let focusedSession: RequestSessionKey?
    let focus: (RequestSessionKey) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(entry.channelName.isEmpty ? "未命名渠道" : entry.channelName).font(.headline)
                    Text("\(ChannelPlatform(rawValue: entry.platform)?.title ?? entry.platform) · \(entry.backendName)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text(entry.receivedAt.formatted(date: .abbreviated, time: .standard))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                    detail("后端", entry.backend.title)
                    detail("回复", entry.delivery.title)
                    if let ms = entry.durationMs { detail("执行耗时", Duration.milliseconds(ms).formatted(.units(allowed: [.minutes, .seconds, .milliseconds]))) }
                    detail("用户", entry.userID)
                    detail("聊天", entry.chatID)
                    detail("请求", entry.id)
                    if let session = entry.sessionID {
                        detail("会话", session)
                    }
                }

                if let session = entry.sessionKey, focusedSession != session {
                    Button("查看完整会话") { focus(session) }
                }

                Divider()
                RequestExchange(entry: entry)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func detail(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(verbatim: value)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.caption)
    }

}

struct RequestExchange: View {
    let entry: RequestLogEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            content("收到的消息", text: entry.input,
                    fallback: entry.attachmentNames.isEmpty ? "无正文记录" : "纯附件消息")
            if !entry.attachmentNames.isEmpty {
                content("附件", text: entry.attachmentNames.joined(separator: "\n"), fallback: "")
            }
            content("机器人回复", text: entry.reply, fallback: "暂无回复")
        }
    }

    private func content(_ title: String, text: String?, fallback: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold))
            if let text, !text.trimmed.isEmpty {
                Text(verbatim: text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(fallback).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

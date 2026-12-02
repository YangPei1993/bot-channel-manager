import SwiftUI

struct ChannelEditor: View {
    @Binding var channel: ChannelConfiguration
    let store: WorkspaceStore
    let onDelete: () -> Void
    @State private var confirmingDelete = false
    @State private var showingBinding = false
    @State private var expiryInput: String?

    private var running: Bool { store.isRunning(channel.id) }
    private var status: String { store.statuses[channel.id] ?? "未启动" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: channel.platform.icon)
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                    .frame(width: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text(channel.name.isEmpty ? "未命名渠道" : channel.name).font(.title2.bold())
                    HStack(spacing: 9) {
                        Text(channel.platform.title).foregroundStyle(.secondary)
                        Label(status, systemImage: status == "已连接" ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(status == "已连接" ? .green : .secondary)
                    }
                    .font(.caption)
                }
                Spacer()
                Button("删除", role: .destructive) { confirmingDelete = true }
                Button("保存") {
                    if commitExpiry() { store.save() }
                }
                    .keyboardShortcut("s", modifiers: .command)
                if running {
                    Button("停止") { store.stop(channel.id) }
                        .buttonStyle(.borderedProminent)
                        .disabled(status == "正在停止")
                } else {
                    Button("启动") {
                        if commitExpiry() { store.start(channel.id) }
                    }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(22)
            Divider()
            Form {
                Section("渠道设置") {
                    TextField("名称", text: $channel.name)
                    Picker("绑定机器人", selection: $channel.profileID) {
                        Text("请选择").tag(UUID?.none)
                        ForEach(store.workspace.profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }
                }
                Section("连接凭证") {
                    credentialFields
                    Text(setupHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Link("查看\(channel.platform.title)设置说明", destination: channel.platform.setupGuide)
                }
                Section("访问权限") {
                    Picker("谁可以调用 AI", selection: $channel.access) {
                        ForEach(ChannelAccess.allCases) { access in
                            Text(access.title).tag(access)
                        }
                    }
                    if channel.access == .allowlist {
                        TextField("允许的用户", text: $channel.allowedUsers,
                                  prompt: Text("\(channel.platform.userExample)，以空格或逗号分隔"))
                    }
                    if channel.access == .disabled {
                        TextField("自动提示语", text: $channel.disabledReplyDraft,
                                  prompt: Text(ChannelConfiguration.defaultDisabledReply), axis: .vertical)
                            .lineLimit(2...5)
                    }
                    Text(accessHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("校验配置") {
                        if commitExpiry() { Task { await store.check(channel.id) } }
                    }
                }
                Section("会话") {
                    TextField("闲置过期时间（小时）", text: Binding(
                        get: { expiryInput ?? channel.expiryHours.formatted(.number.grouping(.never)) },
                        set: { expiryInput = $0 }
                    ))
                    Text("设为 0 时不会因闲置过期。在聊天中发送 /new 可立即开始新会话。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("运行日志") {
                    if let log = store.logs[channel.id], !log.isEmpty {
                        Text(log)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        Text("启动渠道后显示连接状态和错误。").foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
        }
        .sheet(isPresented: $showingBinding) {
            WeComBindingView { botID, secret in
                channel.botID = botID
                channel.secret = secret
                store.save()
                store.notice = "企微机器人已绑定，请选择访问权限后启动。"
                showingBinding = false
            }
        }
        .confirmationDialog("删除这个本地渠道配置？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除渠道", role: .destructive, action: onDelete)
        }
    }

    private func commitExpiry() -> Bool {
        guard let expiryInput else { return true }
        let normalized = expiryInput.trimmed.replacingOccurrences(
            of: Locale.current.decimalSeparator ?? ".", with: "."
        )
        guard let hours = Double(normalized), hours.isFinite, hours >= 0 else {
            store.notice = "会话过期时间须为非负小时数。"
            return false
        }
        channel.expiryHours = hours
        return true
    }

    @ViewBuilder
    private var credentialFields: some View {
        switch channel.platform {
        case .wecom:
            TextField("企微 Bot ID", text: $channel.botID)
            SecureField("企微 Secret", text: $channel.secret)
            if !channel.hasCredential {
                Button("扫码新建企微机器人…") { showingBinding = true }
                    .disabled(running)
            }
        case .feishu:
            TextField("飞书 App ID", text: $channel.botID)
            SecureField("飞书 App Secret", text: $channel.secret)
        case .telegram:
            SecureField("Telegram Bot Token", text: $channel.secret)
        case .slack:
            SecureField("Slack Bot Token（xoxb-）", text: $channel.secret)
            SecureField("Slack App Token（xapp-）", text: Binding(
                get: { channel.appToken ?? "" },
                set: { channel.appToken = $0 }
            ))
        }
    }

    private var setupHint: String {
        switch channel.platform {
        case .wecom: "使用企微智能机器人的 API 长连接凭证。"
        case .feishu: "在飞书应用中开启机器人，订阅接收消息事件并选择长连接。发布版本后可收发。"
        case .telegram: "从 BotFather 获取 Token。由本工具主动轮询，需为该机器人保留一个接收端。"
        case .slack: "开启 Socket Mode，订阅 app_mention 和 message.im，并安装应用到工作区。"
        }
    }

    private var accessHint: String {
        switch channel.access {
        case .everyone:
            "任何能给机器人发消息的人都可以调用绑定的 AI。运行中保存的更改在重新启动后生效。"
        case .allowlist:
            "只处理名单中用户发来的消息。用户可私聊机器人获取自己的白名单 ID。运行中保存的更改在重新启动后生效。"
        case .disabled:
            "暂停 AI 调用，并自动回复此提示语。留空时使用默认提示。重新启动渠道后生效。"
        }
    }
}

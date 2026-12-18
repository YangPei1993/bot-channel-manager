import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ChannelEditor: View {
    @Binding var channel: ChannelConfiguration
    let store: WorkspaceStore
    let onDelete: () -> Void

    @State private var confirmingDelete = false
    @State private var showingBinding = false
    @State private var copiedLogs = false
    @State private var expandedLogs = false
    @State private var expiryInput: String?
    @State private var importingPrompt = false

    private var running: Bool { store.isRunning(channel.id) }
    private var status: String { store.statuses[channel.id] ?? "未启动" }
    private var isChecking: Bool { store.checkingChannels.contains(channel.id) }
    private var boundProfile: BotProfile? { store.profile(for: channel) }

    var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider().overlay(AppTheme.subtleBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    basicsCard
                    credentialsCard
                    accessPolicyCard
                    if boundProfile?.kind == .codex { codexPermissionCard }
                    promptCard
                    sessionCard
                    replyStreamingCard
                    requestRecordingCard
                    runtimeLogCard
                }
                .frame(maxWidth: AppTheme.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 54)
            }
            .background(AppTheme.canvasBackground)
        }
        .sheet(isPresented: $showingBinding) {
            if channel.platform == .weixin {
                WeixinBindingView { credentials in
                    channel.botID = credentials.botID
                    channel.secret = credentials.token
                    channel.weixinBaseURL = credentials.origin
                    channel.weixinOwnerID = credentials.ownerID
                    if channel.access == .allowlist && channel.users.isEmpty {
                        channel.allowedUsers = credentials.ownerID
                    }
                    store.save()
                    showingBinding = false
                }
            } else {
                WeComBindingView { botID, secret in
                    channel.botID = botID
                    channel.secret = secret
                    store.save()
                    store.notice = "企微机器人已绑定，请选择访问权限后启动。"
                    showingBinding = false
                }
            }
        }
        .fileImporter(isPresented: $importingPrompt,
                      allowedContentTypes: [UTType(filenameExtension: "md") ?? .plainText, .plainText]) { result in
            importPrompt(result)
        }
        .confirmationDialog("删除这个本地渠道配置？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除渠道", role: .destructive, action: onDelete)
        } message: {
            Text("删除后会立即停止该渠道的本地连接并移除凭证，不影响远程平台已创建的机器人。")
        }
    }

    // MARK: - 顶部 Hero 栏

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            SquircleIconBadge(
                systemImage: channel.platform.filledIcon,
                gradient: channel.platform.brandGradient,
                size: 46,
                iconScale: 0.45,
                shadowColor: running ? channel.platform.brandColor : .clear
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text(channel.name.isEmpty ? "未命名渠道" : channel.name)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    StatusPillBadge(status: status)
                }

                HStack(spacing: 8) {
                    Text(channel.platform.title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text("·")
                        .foregroundStyle(.secondary.opacity(0.5))

                    HStack(spacing: 4) {
                        Image(systemName: boundProfile?.kind.filledIcon ?? "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(boundProfile?.kind.brandColor ?? AppTheme.warning)
                        Text(boundProfile.map { "路由至 \($0.name)" } ?? "尚未绑定 AI 后端")
                            .font(.system(size: 12))
                            .foregroundStyle(boundProfile == nil ? AppTheme.warning : .secondary)
                    }
                }
            }

            Spacer(minLength: 12)

            HStack(spacing: 9) {
                Menu {
                    Button {
                        checkChannel()
                    } label: {
                        Label("校验配置", systemImage: "checkmark.shield")
                    }
                    .disabled(isChecking)

                    Link(destination: channel.platform.setupGuide) {
                        Label("打开\(channel.platform.title)设置说明", systemImage: "book")
                    }

                    Divider()

                    Button(role: .destructive) {
                        confirmingDelete = true
                    } label: {
                        Label("删除渠道", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 31)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.cardElevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .strokeBorder(AppTheme.inputBorder, lineWidth: 1)
                        )
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .fixedSize()
                .help("更多操作")

                Button {
                    if commitExpiry() { store.save() }
                } label: {
                    Label("保存", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(SecondaryButtonStyle())
                .keyboardShortcut("s", modifiers: .command)

                if running {
                    Button {
                        store.stop(channel.id)
                    } label: {
                        Label(status == "正在停止" ? "正在停止…" : "停止运行", systemImage: "stop.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(color: AppTheme.danger))
                    .disabled(status == "正在停止")
                } else {
                    Button {
                        if commitExpiry() { store.start(channel.id) }
                    } label: {
                        Label("启动渠道", systemImage: "play.fill")
                    }
                    .buttonStyle(PrimaryButtonStyle(color: AppTheme.brandPrimary))
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(AppTheme.cardBackground.opacity(0.92))
    }

    // MARK: - 卡片 1：基础设置

    private var basicsCard: some View {
        SurfaceCard(
            title: "基础与路由",
            subtitle: "定义渠道显示名称，并指定收到消息后交由哪个 AI 后端处理。",
            icon: "slider.horizontal.3",
            iconColor: channel.platform.brandColor
        ) {
            HStack(alignment: .top, spacing: 16) {
                FieldBlock(label: "渠道名称") {
                    ModernTextField(
                        placeholder: "例如：研发群机器人",
                        text: $channel.name,
                        accent: channel.platform.brandColor
                    )
                }

                FieldBlock(label: "绑定 AI 后端") {
                    Menu {
                        Button("暂不绑定") {
                            channel.profileID = nil
                        }
                        if !store.workspace.profiles.isEmpty {
                            Divider()
                            ForEach(store.workspace.profiles) { profile in
                                Button {
                                    channel.profileID = profile.id
                                } label: {
                                    Label("\(profile.name)（\(profile.kind.title)）", systemImage: profile.kind.filledIcon)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if let profile = boundProfile {
                                SquircleIconBadge(
                                    systemImage: profile.kind.filledIcon,
                                    gradient: profile.kind.brandGradient,
                                    size: 20,
                                    iconScale: 0.48
                                )
                                Text(profile.name)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text(profile.kind.title)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            } else {
                                Image(systemName: "exclamationmark.circle")
                                    .foregroundStyle(AppTheme.warning)
                                Text("请选择 AI 后端")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.inputBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .strokeBorder(AppTheme.inputBorder, lineWidth: 1)
                        )
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - 卡片 2：连接凭证

    private var credentialsCard: some View {
        SurfaceCard(
            title: "连接凭证",
            subtitle: channel.platform.shortDescription,
            icon: "key.fill",
            iconColor: channel.platform.brandColor,
            headerTrailing: {
                HStack(spacing: 8) {
                    if channel.hasCredential {
                        Label("已填写", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(AppTheme.success)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Capsule().fill(AppTheme.success.opacity(0.12)))
                    }

                    Link(destination: channel.platform.setupGuide) {
                        HStack(spacing: 4) {
                            Text("配置指南")
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(channel.platform.brandColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4.5)
                        .background(Capsule().fill(channel.platform.brandColor.opacity(0.11)))
                    }
                }
            }
        ) {
            VStack(alignment: .leading, spacing: 14) {
                if channel.platform == .weixin || (channel.platform == .wecom && !channel.hasCredential) {
                    weComQuickBindBanner
                }

                credentialFields

                // 说明与一键校验栏
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary.opacity(0.8))

                    Text(setupHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 12)

                    Button {
                        checkChannel()
                    } label: {
                        HStack(spacing: 6) {
                            if isChecking {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "checkmark.shield.fill")
                            }
                            Text(isChecking ? "校验中…" : "校验配置")
                        }
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: channel.platform.brandColor))
                    .disabled(isChecking)
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(AppTheme.inputBackground.opacity(0.85))
                )
            }
        }
    }

    private var weComQuickBindBanner: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(channel.platform.brandGradient)
                Image(systemName: "qrcode.viewfinder")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 42, height: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(channel.platform == .weixin ? "扫码绑定个人微信" : "扫码一键创建企微智能机器人")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                Text(channel.platform == .weixin
                     ? "使用自己的微信扫码并确认授权，登录凭证保存在本机。"
                     : "无需手动复制参数，手机企业微信扫码确认后将自动写入 Bot ID 与 Secret。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 10)

            Button {
                showingBinding = true
            } label: {
                Label(channel.platform == .weixin ? (channel.hasCredential ? "重新绑定" : "扫码绑定") : "扫码新建", systemImage: "qrcode")
            }
            .buttonStyle(PrimaryButtonStyle(color: channel.platform.brandColor))
            .disabled(running)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(channel.platform.brandColor.opacity(0.08))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(channel.platform.brandColor.opacity(0.24), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var credentialFields: some View {
        switch channel.platform {
        case .wecom:
            VStack(spacing: 12) {
                FieldBlock(label: "企微 Bot ID") {
                    ModernTextField(
                        placeholder: "输入智能机器人 Bot ID",
                        text: $channel.botID,
                        monospaced: true,
                        accent: channel.platform.brandColor
                    )
                }
                FieldBlock(label: "企微 Secret") {
                    ModernSecretField(
                        placeholder: "输入智能机器人 Secret",
                        text: $channel.secret,
                        accent: channel.platform.brandColor
                    )
                }
            }
        case .weixin:
            VStack(spacing: 12) {
                FieldBlock(label: "微信 Bot ID") {
                    ModernTextField(placeholder: "扫码后自动填写", text: $channel.botID,
                                    monospaced: true, accent: channel.platform.brandColor)
                }
                FieldBlock(label: "微信 Bot Token") {
                    ModernSecretField(placeholder: "扫码后自动填写", text: $channel.secret,
                                      accent: channel.platform.brandColor)
                }
                if let owner = channel.weixinOwnerID {
                    FieldBlock(label: "绑定用户") {
                        Text(owner)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                    }
                }
            }
        case .feishu:
            VStack(spacing: 12) {
                FieldBlock(label: "飞书 App ID") {
                    ModernTextField(
                        placeholder: "cli_xxxxxxxxxxxxxxxx",
                        text: $channel.botID,
                        monospaced: true,
                        accent: channel.platform.brandColor
                    )
                }
                FieldBlock(label: "飞书 App Secret") {
                    ModernSecretField(
                        placeholder: "输入飞书应用 App Secret",
                        text: $channel.secret,
                        accent: channel.platform.brandColor
                    )
                }
            }
        case .telegram:
            FieldBlock(label: "Telegram Bot Token") {
                ModernSecretField(
                    placeholder: "123456789:AAHxxxxxxxxxxxxxxxxxxxxxxxx",
                    text: $channel.secret,
                    accent: channel.platform.brandColor
                )
            }
        case .slack:
            VStack(spacing: 12) {
                FieldBlock(label: "Slack Bot Token", badge: "xoxb-") {
                    ModernSecretField(
                        placeholder: "xoxb-…",
                        text: $channel.secret,
                        accent: channel.platform.brandColor
                    )
                }
                FieldBlock(label: "Slack App Token", badge: "xapp-") {
                    ModernSecretField(
                        placeholder: "xapp-1-xxxxxxxxxxxx-xxxxxxxxxxxx",
                        text: Binding(
                            get: { channel.appToken ?? "" },
                            set: { channel.appToken = $0 }
                        ),
                        accent: channel.platform.brandColor
                    )
                }
            }
        }
    }

    // MARK: - 卡片 3：访问权限

    private var accessPolicyCard: some View {
        SurfaceCard(
            title: "访问权限",
            subtitle: "控制哪些成员发来的消息可以触发绑定的 AI 后端。",
            icon: "shield.lefthalf.filled",
            iconColor: channel.access.tint
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    ForEach(ChannelAccess.allCases) { access in
                        SelectableOptionCard(
                            title: access.shortTitle,
                            subtitle: access.subtitle,
                            icon: access.icon,
                            accent: access.tint,
                            selected: channel.access == access
                        ) {
                            withAnimation(.easeOut(duration: 0.16)) {
                                channel.access = access
                            }
                        }
                    }
                }

                if channel.access == .allowlist {
                    VStack(alignment: .leading, spacing: 10) {
                        FieldBlock(
                            label: "允许的用户白名单",
                            badge: "\(channel.users.count) 人",
                            control: {
                                ModernTextField(
                                    placeholder: "\(channel.platform.userExample)，以空格或逗号分隔",
                                    text: $channel.allowedUsers,
                                    monospaced: true,
                                    accent: channel.access.tint
                                )
                            }
                        )

                        if !channel.users.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(channel.users, id: \.self) { user in
                                        HStack(spacing: 5) {
                                            Image(systemName: "person.fill")
                                                .font(.system(size: 9.5))
                                                .foregroundStyle(channel.access.tint)
                                            Text(user)
                                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                                .foregroundStyle(.primary)
                                            Button {
                                                removeAllowedUser(user)
                                            } label: {
                                                Image(systemName: "xmark")
                                                    .font(.system(size: 8.5, weight: .bold))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .buttonStyle(.plain)
                                            .help("移出白名单")
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4.5)
                                        .background(
                                            Capsule().fill(channel.access.tint.opacity(0.11))
                                        )
                                        .overlay(
                                            Capsule().strokeBorder(channel.access.tint.opacity(0.24), lineWidth: 0.75)
                                        )
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.inputBackground.opacity(0.65))
                    )
                }

                if channel.access == .disabled {
                    VStack(alignment: .leading, spacing: 12) {
                        FieldBlock(label: "自动回复提示语", badge: "支持多行") {
                            ZStack(alignment: .topLeading) {
                                if channel.disabledReplyDraft.isEmpty {
                                    Text(ChannelConfiguration.defaultDisabledReply)
                                        .font(.system(size: 13))
                                        .foregroundStyle(.secondary.opacity(0.6))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 10)
                                        .allowsHitTesting(false)
                                }
                                TextEditor(text: $channel.disabledReplyDraft)
                                    .font(.system(size: 13))
                                    .scrollContentBackground(.hidden)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: 74, maxHeight: 130)
                            }
                            .background(
                                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                    .fill(AppTheme.inputBackground)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                    .strokeBorder(AppTheme.inputBorder, lineWidth: 1)
                            )
                        }

                        // C 端实时消息气泡预览
                        VStack(alignment: .leading, spacing: 6) {
                            Text("用户侧回复预览")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)

                            HStack(alignment: .top, spacing: 9) {
                                SquircleIconBadge(
                                    systemImage: channel.platform.filledIcon,
                                    gradient: channel.platform.brandGradient,
                                    size: 24,
                                    iconScale: 0.45
                                )
                                Text(channel.disabledReplyDraft.trimmed.isEmpty
                                     ? ChannelConfiguration.defaultDisabledReply
                                     : channel.disabledReplyDraft)
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .fill(AppTheme.cardBackground)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                                            .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
                                    )
                                Spacer(minLength: 20)
                            }
                        }
                    }
                    .padding(14)
                    .background(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(AppTheme.warning.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(AppTheme.warning.opacity(0.18), lineWidth: 1)
                    )
                }

                Text(accessHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var promptCard: some View {
        SurfaceCard(
            title: "渠道提示词",
            subtitle: "为此渠道定义机器人的身份、行为规则和回复格式。",
            icon: "doc.text",
            iconColor: channel.platform.brandColor,
            headerTrailing: {
                Button("导入 Markdown…", systemImage: "square.and.arrow.down") { importingPrompt = true }
                    .buttonStyle(SecondaryButtonStyle(tint: channel.platform.brandColor))
            }
        ) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack(alignment: .topLeading) {
                    if channel.promptMarkdownText.isEmpty {
                        Text("# 角色\n# 行为规则\n# 回复格式")
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $channel.promptMarkdownText)
                        .scrollContentBackground(.hidden)
                        .padding(7)
                        .frame(minHeight: 130)
                        .accessibilityLabel("渠道提示词 Markdown")
                }
                .font(.system(.callout, design: .monospaced))
                .background(AppTheme.inputBackground, in: RoundedRectangle(cornerRadius: AppTheme.controlRadius))
                .overlay {
                    RoundedRectangle(cornerRadius: AppTheme.controlRadius)
                        .strokeBorder(AppTheme.inputBorder)
                        .allowsHitTesting(false)
                }
                Text("保存并重新启动渠道后生效。内置后端在新会话和提示词变更时携带提示词。工具权限由后端运行模式控制。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var sessionCard: some View {
        SurfaceCard(title: "会话", icon: "clock.arrow.circlepath", iconColor: channel.platform.brandColor) {
            FieldBlock(label: "闲置过期时间（小时）",
                       hint: "设为 0 可关闭闲置过期。发送 /new 可以重开会话，企微群里可发送 @机器人 /new。") {
                ModernTextField(
                    placeholder: "24",
                    text: Binding(
                        get: { expiryInput ?? channel.expiryHours.formatted(.number.grouping(.never)) },
                        set: { expiryInput = $0 }
                    ),
                    accent: channel.platform.brandColor
                )
                .accessibilityLabel("闲置过期时间（小时）")
                .frame(maxWidth: 220)
            }
        }
    }

    private var codexPermissionCard: some View {
        SurfaceCard(
            title: "Codex 执行权限",
            subtitle: "保存后重新启动渠道生效。",
            icon: "terminal",
            iconColor: channel.platform.brandColor
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Picker("沙箱模式", selection: $channel.codexSandbox) {
                    ForEach(CodexSandbox.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Text(channel.codexSandbox == .fullAccess
                     ? "获准用户可以触发 Codex 在本机账号权限内执行命令，无需沙箱审批。"
                     : "Codex 在只读沙箱内执行。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var replyStreamingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("流式回复", isOn: Binding(
                get: { channel.streamsReplies },
                set: { store.setStreaming($0, for: channel.id) }
            ))
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .semibold))
            Text(channel.platform == .wecom
                 ? "企微处理消息时会显示等待动画。开关自动保存，下一条消息生效。"
                 : "开关自动保存，下一条消息生效。后端只提供最终结果时，完成后一次发送。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    private var requestRecordingCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("记录请求和回复", isOn: $channel.recordsRequests)
                .toggleStyle(.switch)
                .font(.system(size: 13, weight: .semibold))
            Text("消息与回复保存在本机，可在「请求记录」查看，保留 30 天。保存后重新启动渠道生效。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - 实时日志终端

    private var runtimeLogCard: some View {
        let rawLog = store.logs[channel.id] ?? ""
        let lines = rawLog.split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
            .filter { !$0.isEmpty }

        return VStack(spacing: 0) {
            // 终端顶栏
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    StatusPulseDot(state: ConnectionVisualState(status: status), size: 6.5)
                    Text("实时运行日志")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }

                if !lines.isEmpty {
                    Text("\(lines.count) 行")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.5))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(.white.opacity(0.08)))
                }

                Spacer()

                if !rawLog.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(rawLog, forType: .string)
                        copiedLogs = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedLogs = false
                        }
                    } label: {
                        Label(copiedLogs ? "已复制" : "复制", systemImage: copiedLogs ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(copiedLogs ? AppTheme.success : .white.opacity(0.75))
                    }
                    .buttonStyle(.plain)

                    Button {
                        store.clearLog(channel.id)
                    } label: {
                        Label("清空", systemImage: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    withAnimation(.easeOut(duration: 0.18)) {
                        expandedLogs.toggle()
                    }
                } label: {
                    Image(systemName: expandedLogs ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.plain)
                .help(expandedLogs ? "收起高度" : "展开高度")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(AppTheme.terminalHeader)

            Divider().overlay(AppTheme.terminalBorder)

            // 终端内容区
            if lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "terminal")
                        .font(.system(size: 20))
                        .foregroundStyle(.white.opacity(0.28))
                    Text("启动渠道后，这里会实时展示连接握手、收发事件与诊断信息。")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.48))
                }
                .frame(maxWidth: .infinity)
                .frame(height: 110)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 4) {
                            ForEach(Array(lines.enumerated()), id: \.offset) { idx, line in
                                HStack(alignment: .top, spacing: 10) {
                                    Text("\(idx + 1)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(.white.opacity(0.26))
                                        .frame(width: 26, alignment: .trailing)
                                    Text(line)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(logColor(for: line))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .id(idx)
                            }
                        }
                        .padding(14)
                    }
                    .frame(height: expandedLogs ? 340 : 185)
                    .onChange(of: lines.count) { _, newCount in
                        if newCount > 0 {
                            withAnimation(.easeOut(duration: 0.15)) {
                                proxy.scrollTo(newCount - 1, anchor: .bottom)
                            }
                        }
                    }
                }
            }
        }
        .background(AppTheme.terminalSurface)
        .clipShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(AppTheme.terminalBorder, lineWidth: 1)
        )
        .shadow(color: AppTheme.cardShadowColor, radius: 10, y: 3)
    }

    // MARK: - 辅助逻辑

    private func importPrompt(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            channel.promptMarkdownText = try String(contentsOf: url, encoding: .utf8)
            store.notice = "已导入 Markdown 提示词，请保存配置。"
        } catch {
            store.notice = "读取提示词失败，请选择 UTF-8 编码的 Markdown 或纯文本文件。"
        }
    }

    private func checkChannel() {
        if commitExpiry() { Task { await store.check(channel.id) } }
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

    private func removeAllowedUser(_ target: String) {
        let updated = channel.users.filter { $0 != target }
        channel.allowedUsers = updated.joined(separator: ", ")
    }

    private func logColor(for line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains("error") || lower.contains("fail") || line.contains("失败") || line.contains("错误") {
            return Color(nsColor: AppTheme.rgb(252, 129, 129))
        }
        if lower.contains("status=connected") || line.contains("已连接") {
            return Color(nsColor: AppTheme.rgb(74, 222, 128))
        }
        if lower.contains("warn") || lower.contains("reconnect") || line.contains("白名单外") || line.contains("重连") {
            return Color(nsColor: AppTheme.rgb(251, 191, 36))
        }
        return Color.white.opacity(0.84)
    }

    private var setupHint: String {
        switch channel.platform {
        case .wecom: "使用企微智能机器人的 API 长连接凭证。"
        case .weixin: "使用手机微信扫码绑定。在微信 ClawBot 会话中发送消息，支持私聊及附件。"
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

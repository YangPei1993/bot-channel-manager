import SwiftUI

struct OverviewView: View {
    let store: WorkspaceStore
    let onSelectChannel: (UUID) -> Void
    let onSelectBot: (UUID) -> Void
    let onAddChannel: (ChannelPlatform) -> Void
    let onAddBot: () -> Void

    private let channelColumns = [
        GridItem(.adaptive(minimum: 300, maximum: 420), spacing: 14)
    ]

    private let botColumns = [
        GridItem(.adaptive(minimum: 220, maximum: 320), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroHeader
                metricsStrip
                channelsSection
                backendsSection
            }
            .frame(maxWidth: AppTheme.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 44)
        }
        .background(AppTheme.canvasBackground)
    }

    // MARK: - 顶部标题与快捷操作

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 16) {
            SquircleIconBadge(
                systemImage: "point.3.connected.trianglepath.dotted",
                gradient: AppTheme.brandGradient,
                size: 48,
                iconScale: 0.44,
                shadowColor: AppTheme.brandPrimary
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("连接控制台")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.primary)
                Text("集中管理企业微信、飞书、Telegram 与 Slack 到本地 AI 后端的实时桥接。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 16)

            if store.runningChannelCount > 0 {
                Button {
                    store.stopAll()
                } label: {
                    Label("停止全部", systemImage: "stop.fill")
                }
                .buttonStyle(SecondaryButtonStyle(tint: AppTheme.danger))
            }

            Menu {
                ForEach(ChannelPlatform.allCases) { platform in
                    Button {
                        onAddChannel(platform)
                    } label: {
                        Label(platform.title, systemImage: platform.filledIcon)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                    Text("添加渠道")
                        .font(.system(size: 13, weight: .semibold))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .bold))
                        .opacity(0.85)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                        .fill(AppTheme.brandGradient)
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                        )
                )
                .shadow(color: AppTheme.brandPrimary.opacity(0.28), radius: 6, y: 2)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .fixedSize()
        }
    }

    // MARK: - 关键指标卡片

    private var metricsStrip: some View {
        HStack(spacing: 14) {
            MetricTile(
                title: "在线渠道",
                value: "\(store.connectedChannelCount)",
                caption: store.runningChannelCount > 0
                    ? "共 \(store.runningChannelCount) 个运行中"
                    : "点击下方卡片一键启动",
                icon: "bolt.horizontal.circle.fill",
                tint: AppTheme.success,
                highlightDot: store.connectedChannelCount > 0
            )

            MetricTile(
                title: "已配置渠道",
                value: "\(store.workspace.channels.filter(\.hasCredential).count)",
                caption: "共 \(store.workspace.channels.count) 个渠道",
                icon: "bubble.left.and.bubble.right.fill",
                tint: AppTheme.info
            )

            MetricTile(
                title: "AI 后端",
                value: "\(store.workspace.profiles.count)",
                caption: store.targets.isEmpty
                    ? "支持 OpenMausBot / Codex / CLI"
                    : "已发现 \(store.targets.count) 个 OpenMausBot 目标",
                icon: "cpu.fill",
                tint: Color(nsColor: AppTheme.rgb(139, 92, 246))
            )
        }
    }

    // MARK: - 渠道连接网格

    private var channelsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("消息渠道")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(store.workspace.channels.count)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                Spacer()
            }

            if store.workspace.channels.isEmpty {
                emptyChannelsCard
            } else {
                LazyVGrid(columns: channelColumns, spacing: 14) {
                    ForEach(store.workspace.channels) { channel in
                        OverviewChannelCard(
                            channel: channel,
                            profile: store.profile(for: channel),
                            status: store.statuses[channel.id] ?? "未启动",
                            running: store.isRunning(channel.id),
                            onOpen: { onSelectChannel(channel.id) },
                            onToggleRun: {
                                if store.isRunning(channel.id) {
                                    store.stop(channel.id)
                                } else {
                                    store.start(channel.id)
                                }
                            }
                        )
                    }
                }
            }
        }
    }

    private var emptyChannelsCard: some View {
        VStack(spacing: 16) {
            Text("选择一个平台，开始连接你的 AI 机器人")
                .font(.system(size: 14, weight: .semibold))
            Text("凭证保存在本机，支持多平台同时运行。")
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)

            HStack(spacing: 12) {
                ForEach(ChannelPlatform.allCases) { platform in
                    Button {
                        onAddChannel(platform)
                    } label: {
                        VStack(spacing: 10) {
                            SquircleIconBadge(
                                systemImage: platform.filledIcon,
                                gradient: platform.brandGradient,
                                size: 40,
                                shadowColor: platform.brandColor
                            )
                            Text(platform.title)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(AppTheme.cardElevated)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .fill(AppTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
        )
    }

    // MARK: - AI 后端列表

    private var backendsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("AI 后端")
                    .font(.system(size: 15, weight: .semibold))
                Text("\(store.workspace.profiles.count)")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.secondary.opacity(0.12)))
                Spacer()
                Button {
                    onAddBot()
                } label: {
                    Label("新建后端", systemImage: "plus")
                }
                .buttonStyle(SecondaryButtonStyle())
            }

            LazyVGrid(columns: botColumns, spacing: 12) {
                ForEach(store.workspace.profiles) { profile in
                    OverviewBotCard(
                        profile: profile,
                        boundCount: store.channels(using: profile.id).count,
                        onOpen: { onSelectBot(profile.id) }
                    )
                }
            }
        }
    }
}

// MARK: - 子卡片组件

private struct MetricTile: View {
    let title: String
    let value: String
    let caption: String
    let icon: String
    let tint: Color
    var highlightDot: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.14))
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .frame(width: 28, height: 28)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(value)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.primary)
                if highlightDot {
                    StatusPulseDot(state: .connected, size: 7)
                }
            }

            Text(caption)
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .fill(AppTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
        )
        .shadow(color: AppTheme.cardShadowColor, radius: 8, y: 2)
    }
}

private struct OverviewChannelCard: View {
    let channel: ChannelConfiguration
    let profile: BotProfile?
    let status: String
    let running: Bool
    let onOpen: () -> Void
    let onToggleRun: () -> Void
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                SquircleIconBadge(
                    systemImage: channel.platform.filledIcon,
                    gradient: channel.platform.brandGradient,
                    size: 40,
                    shadowColor: running ? channel.platform.brandColor : .clear
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(channel.name.isEmpty ? "未命名渠道" : channel.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(channel.platform.title)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                StatusPillBadge(status: status, compact: true)
            }

            // 路由与权限摘要胶囊
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: profile?.kind.filledIcon ?? "exclamationmark.triangle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(profile?.kind.brandColor ?? AppTheme.warning)
                    Text(profile?.name ?? "未绑定后端")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.85))
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(AppTheme.inputBackground))

                HStack(spacing: 4) {
                    Image(systemName: channel.access.icon)
                        .font(.system(size: 10))
                        .foregroundStyle(channel.access.tint)
                    Text(accessSummary)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(channel.access.tint.opacity(0.10)))

                Spacer(minLength: 0)
            }

            Divider()
                .overlay(AppTheme.subtleBorder)

            HStack(spacing: 10) {
                if !channel.hasCredential {
                    Label("待填凭证", systemImage: "key.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AppTheme.warning)
                } else {
                    Label("凭证就绪", systemImage: "checkmark.seal.fill")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("配置", action: onOpen)
                    .buttonStyle(SecondaryButtonStyle())

                Button(action: onToggleRun) {
                    Label(running ? "停止" : "启动", systemImage: running ? "stop.fill" : "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle(color: running ? AppTheme.danger : AppTheme.brandPrimary))
                .disabled(status == "正在停止")
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .fill(AppTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(
                    hovering ? channel.platform.brandColor.opacity(0.42) : AppTheme.cardBorder,
                    lineWidth: hovering ? 1.25 : 1
                )
        )
        .shadow(color: AppTheme.cardShadowColor, radius: hovering ? 14 : 8, y: hovering ? 5 : 2)
        .contentShape(RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.16), value: hovering)
    }

    private var accessSummary: String {
        switch channel.access {
        case .everyone: "所有用户"
        case .allowlist: "白名单 · \(channel.users.count)人"
        case .disabled: "已暂停 AI"
        }
    }
}

private struct OverviewBotCard: View {
    let profile: BotProfile
    let boundCount: Int
    let onOpen: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                SquircleIconBadge(
                    systemImage: profile.kind.filledIcon,
                    gradient: profile.kind.brandGradient,
                    size: 36,
                    shadowColor: hovering ? profile.kind.brandColor : .clear
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text(profile.name.isEmpty ? "未命名机器人" : profile.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("\(profile.kind.title) · \(boundCount) 个渠道使用")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary.opacity(hovering ? 0.9 : 0.45))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppTheme.cardBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(hovering ? profile.kind.brandColor.opacity(0.4) : AppTheme.cardBorder, lineWidth: 1)
            )
            .shadow(color: AppTheme.cardShadowColor, radius: hovering ? 10 : 5, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

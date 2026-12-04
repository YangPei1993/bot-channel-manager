import SwiftUI

private enum SidebarSelection: Hashable {
    case overview
    case requests
    case bot(UUID)
    case channel(UUID)
    case localCLIs
}

struct ContentView: View {
    @Bindable var store: WorkspaceStore
    @State private var selection: SidebarSelection = .overview
    @State private var toastDismissTask: Task<Void, Never>?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 235, ideal: 255, max: 300)
        } detail: {
            ZStack(alignment: .bottom) {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppTheme.canvasBackground)

                if !store.notice.isEmpty {
                    FloatingNoticeToast(
                        message: store.notice,
                        level: NoticeLevel.infer(from: store.notice),
                        onDismiss: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                store.notice = ""
                            }
                        }
                    )
                    .padding(.horizontal, 24)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.84), value: store.notice)
        }
        .onChange(of: store.notice) { _, newValue in
            toastDismissTask?.cancel()
            guard !newValue.isEmpty else { return }
            let level = NoticeLevel.infer(from: newValue)
            // 仅对成功和普通提示自动消隐，错误/警告保留让用户阅读
            guard level == .success || level == .info else { return }
            toastDismissTask = Task {
                try? await Task.sleep(for: .seconds(4.2))
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    if store.notice == newValue {
                        withAnimation(.easeOut(duration: 0.25)) {
                            store.notice = ""
                        }
                    }
                }
            }
        }
        .task {
            async let openMaus: Void = store.refreshOpenMausBot()
            await store.refreshCLIs()
            await openMaus
        }
    }

    // MARK: - 侧边栏

    private var sidebar: some View {
        VStack(spacing: 0) {
            // 顶部品牌识别区（留出交通灯按钮呼吸空间）
            HStack(spacing: 10) {
                SquircleIconBadge(
                    systemImage: "bubble.left.and.bubble.right.fill",
                    gradient: AppTheme.brandGradient,
                    size: 30,
                    iconScale: 0.45,
                    shadowColor: AppTheme.brandPrimary
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("机器人渠道")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.primary)
                    Text(store.connectedChannelCount > 0 ? "\(store.connectedChannelCount) 个渠道在线" : "本地 AI 桥接中心")
                        .font(.system(size: 11))
                        .foregroundStyle(store.connectedChannelCount > 0 ? AppTheme.success : .secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // 总览入口
                    SidebarNavRow(
                        title: "总览控制台",
                        subtitle: nil,
                        isSelected: selection == .overview,
                        accent: AppTheme.brandPrimary,
                        leading: {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(selection == .overview ? AppTheme.brandPrimary.opacity(0.20) : Color.secondary.opacity(0.12))
                                Image(systemName: "square.grid.2x2.fill")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(selection == .overview ? AppTheme.brandPrimary : .secondary)
                            }
                            .frame(width: 26, height: 26)
                        },
                        trailing: {
                            if store.connectedChannelCount > 0 {
                                Text("\(store.connectedChannelCount)")
                                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                    .foregroundStyle(AppTheme.success)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(AppTheme.success.opacity(0.15)))
                            }
                        },
                        action: { selection = .overview }
                    )
                    SidebarNavRow(
                        title: "请求记录",
                        subtitle: nil,
                        isSelected: selection == .requests,
                        accent: AppTheme.brandPrimary,
                        leading: {
                            SquircleIconBadge(
                                systemImage: "list.bullet.rectangle",
                                gradient: AppTheme.brandGradient,
                                size: 26
                            )
                        },
                        trailing: { EmptyView() },
                        action: { selection = .requests }
                    )

                    // 渠道列表
                    VStack(alignment: .leading, spacing: 4) {
                        SidebarSectionHeader(title: "消息渠道", count: store.workspace.channels.count)

                        if store.workspace.channels.isEmpty {
                            Text("暂未配置渠道")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary.opacity(0.75))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(store.workspace.channels) { channel in
                                let status = store.statuses[channel.id] ?? "未启动"
                                let visual = ConnectionVisualState(status: status)
                                let botName = store.profile(for: channel)?.name ?? "未绑定"
                                SidebarNavRow(
                                    title: channel.name.isEmpty ? "未命名渠道" : channel.name,
                                    subtitle: "\(channel.platform.title) · \(botName)",
                                    isSelected: selection == .channel(channel.id),
                                    accent: channel.platform.brandColor,
                                    leading: {
                                        SquircleIconBadge(
                                            systemImage: channel.platform.filledIcon,
                                            gradient: channel.platform.brandGradient,
                                            size: 26,
                                            iconScale: 0.46
                                        )
                                    },
                                    trailing: {
                                        StatusPulseDot(state: visual, size: 6.5)
                                    },
                                    action: { selection = .channel(channel.id) }
                                )
                            }
                        }
                    }

                    // 机器人（AI 后端）列表
                    VStack(alignment: .leading, spacing: 4) {
                        SidebarSectionHeader(title: "AI 后端", count: store.workspace.profiles.count)

                        ForEach(store.workspace.profiles) { profile in
                            SidebarNavRow(
                                title: profile.name.isEmpty ? "未命名机器人" : profile.name,
                                subtitle: profile.kind.title,
                                isSelected: selection == .bot(profile.id),
                                accent: profile.kind.brandColor,
                                leading: {
                                    SquircleIconBadge(
                                        systemImage: profile.kind.filledIcon,
                                        gradient: profile.kind.brandGradient,
                                        size: 26,
                                        iconScale: 0.44
                                    )
                                },
                                trailing: { EmptyView() },
                                action: { selection = .bot(profile.id) }
                            )
                        }

                        SidebarNavRow(
                            title: "本机 CLI",
                            subtitle: "检测与安装",
                            isSelected: selection == .localCLIs,
                            accent: AppTheme.brandPrimary,
                            leading: {
                                SquircleIconBadge(
                                    systemImage: "terminal",
                                    gradient: AppTheme.brandGradient,
                                    size: 26
                                )
                            },
                            trailing: { EmptyView() },
                            action: { selection = .localCLIs }
                        )
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
            }

            Divider()
                .overlay(AppTheme.subtleBorder)

            // 底部快捷添加栏
            HStack(spacing: 8) {
                Menu {
                    ForEach(ChannelPlatform.allCases) { platform in
                        Button {
                            selection = .channel(store.addChannel(platform))
                        } label: {
                            Label(platform.title, systemImage: platform.filledIcon)
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus.circle.fill")
                            .foregroundStyle(AppTheme.brandPrimary)
                        Text("添加渠道")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(AppTheme.brandPrimary.opacity(0.11))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(AppTheme.brandPrimary.opacity(0.22), lineWidth: 0.75)
                    )
                }
                .menuStyle(.button)
                .buttonStyle(.plain)

                Button {
                    selection = .bot(store.addBot())
                } label: {
                    Image(systemName: "cpu")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.secondary.opacity(0.10))
                        )
                }
                .buttonStyle(.plain)
                .help("新建 AI 后端")
                .accessibilityLabel("新建 AI 后端")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
        .background(AppTheme.sidebarBackground)
    }

    // MARK: - 详情区路由

    @ViewBuilder
    private var detailContent: some View {
        switch selection {
        case .overview:
            OverviewView(
                store: store,
                onSelectChannel: { selection = .channel($0) },
                onSelectBot: { selection = .bot($0) },
                onAddChannel: { selection = .channel(store.addChannel($0)) },
                onAddBot: { selection = .bot(store.addBot()) }
            )
        case .requests:
            RequestLogView()
        case .localCLIs:
            LocalCLIView(store: store, onAdd: { selection = .bot(store.addBot($0)) })
        case .bot(let id):
            if let index = store.workspace.profiles.firstIndex(where: { $0.id == id }) {
                BotEditor(
                    profile: $store.workspace.profiles[index],
                    store: store,
                    onDelete: {
                        if store.deleteBot(id) {
                            selection = .overview
                        }
                    }
                )
                .id(id)
            } else {
                emptyFallback
            }
        case .channel(let id):
            if let index = store.workspace.channels.firstIndex(where: { $0.id == id }) {
                ChannelEditor(
                    channel: $store.workspace.channels[index],
                    store: store,
                    onDelete: {
                        store.deleteChannel(id)
                        selection = .overview
                    }
                )
                .id(id)
            } else {
                emptyFallback
            }
        }
    }

    private var emptyFallback: some View {
        VStack(spacing: 12) {
            Image(systemName: "sidebar.left")
                .font(.system(size: 32))
                .foregroundStyle(.secondary.opacity(0.6))
            Text("请选择一个渠道或 AI 后端")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
            Button("返回总览") { selection = .overview }
                .buttonStyle(SecondaryButtonStyle())
        }
    }
}

// MARK: - 侧边栏辅助组件

private struct SidebarSectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
            Spacer()
            Text("\(count)")
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary.opacity(0.75))
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 2)
    }
}

private struct SidebarNavRow<Leading: View, Trailing: View>: View {
    let title: String
    let subtitle: String?
    let isSelected: Bool
    let accent: Color
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                leading

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.88))
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                trailing
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        isSelected
                            ? accent.opacity(0.14)
                            : (hovering ? Color.primary.opacity(0.05) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(isSelected ? accent.opacity(0.28) : Color.clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .animation(.easeOut(duration: 0.14), value: isSelected)
    }
}

import AppKit
import SwiftUI

struct BotEditor: View {
    @Binding var profile: BotProfile
    let store: WorkspaceStore
    let onDelete: () -> Void

    @State private var confirmingDelete = false

    private var boundChannels: [ChannelConfiguration] {
        store.channels(using: profile.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            heroHeader
            Divider().overlay(AppTheme.subtleBorder)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    basicsCard
                    engineConfigCard
                    if !boundChannels.isEmpty {
                        boundChannelsCard
                    }
                }
                .frame(maxWidth: AppTheme.contentMaxWidth, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 54)
            }
            .background(AppTheme.canvasBackground)
        }
        .onChange(of: profile.kind) { _, kind in
            profile.executable = ""
            profile.target = kind == .openMausBot ? "MausBot" : ""
            profile.targetType = .name
        }
        .confirmationDialog("删除这个本地机器人配置？", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("删除机器人", role: .destructive, action: onDelete)
        } message: {
            Text("若仍有渠道绑定此机器人，需先在对应渠道中切换其他 AI 后端。")
        }
    }

    // MARK: - 顶部 Hero 栏

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            SquircleIconBadge(
                systemImage: profile.kind.filledIcon,
                gradient: profile.kind.brandGradient,
                size: 46,
                iconScale: 0.44,
                shadowColor: profile.kind.brandColor
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 10) {
                    Text(profile.name.isEmpty ? "未命名机器人" : profile.name)
                        .font(.system(size: 19, weight: .bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(profile.kind.title)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(profile.kind.brandColor)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Capsule().fill(profile.kind.brandColor.opacity(0.14)))
                }

                Text(boundChannels.isEmpty
                     ? "AI 后端 · 暂未被渠道绑定"
                     : "AI 后端 · 正在服务 \(boundChannels.count) 个消息渠道")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 12)

            HStack(spacing: 9) {
                Button {
                    confirmingDelete = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AppTheme.danger.opacity(0.85))
                        .frame(width: 32, height: 31)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.danger.opacity(0.08))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .strokeBorder(AppTheme.danger.opacity(0.2), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .help("删除机器人")

                Button {
                    store.save()
                } label: {
                    Label("保存配置", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(PrimaryButtonStyle(color: profile.kind.brandColor))
                .keyboardShortcut("s", modifiers: .command)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
        .background(AppTheme.cardBackground.opacity(0.92))
    }

    // MARK: - 卡片 1：基本设置与引擎类型

    private var basicsCard: some View {
        SurfaceCard(
            title: "基本设置",
            subtitle: "设置机器人名称，并选择对应的底层 AI 执行引擎。",
            icon: "cpu.fill",
            iconColor: profile.kind.brandColor
        ) {
            VStack(alignment: .leading, spacing: 16) {
                FieldBlock(label: "机器人名称") {
                    ModernTextField(
                        placeholder: "例如：研发助手 / Codex 只读",
                        text: $profile.name,
                        accent: profile.kind.brandColor
                    )
                }

                FieldBlock(label: "后端引擎类型") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10)], spacing: 10) {
                        ForEach(BackendKind.allCases) { kind in
                            SelectableOptionCard(
                                title: kind.title,
                                subtitle: kind.shortDescription,
                                icon: kind.filledIcon,
                                accent: kind.brandColor,
                                selected: profile.kind == kind
                            ) {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    profile.kind = kind
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 卡片 2：引擎专属参数

    @ViewBuilder
    private var engineConfigCard: some View {
        switch profile.kind {
        case .openMausBot: openMausBotCard
        case .codex, .claude, .gemini, .opencode, .cursor:
            if let option = AgentCLI.option(for: profile.kind) { cliCard(option) }
        case .custom: customCLICard
        }
    }

    private var openMausBotCard: some View {
        let isAuthorized = store.openMausBotStatus.contains("已授权")
        let isWarning = store.openMausBotStatus.contains("无法读取") || store.openMausBotStatus.contains("未获得") || store.openMausBotStatus.contains("失败")
        let statusColor: Color = isAuthorized ? AppTheme.success : (isWarning ? AppTheme.warning : AppTheme.info)

        return SurfaceCard(
            title: "OpenMausBot 连接",
            subtitle: "同一聊天会继续使用已有会话，不同聊天各有独立上下文。",
            icon: "sparkles",
            iconColor: BackendKind.openMausBot.brandColor,
            headerTrailing: {
                Button {
                    store.openMausBotApp()
                } label: {
                    Label("打开应用", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(SecondaryButtonStyle())
            }
        ) {
            VStack(alignment: .leading, spacing: 16) {
                // 桌面端连接状态横幅
                HStack(spacing: 12) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 8, height: 8)
                        .shadow(color: statusColor.opacity(0.6), radius: 4)

                    Text(store.openMausBotStatus)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 10)

                    Button {
                        Task { await store.refreshOpenMausBot() }
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    Button {
                        Task { await store.linkOpenMausBot() }
                    } label: {
                        HStack(spacing: 6) {
                            if store.linking {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "checkmark.seal.fill")
                            }
                            Text(store.linking ? "授权中…" : "授权发消息")
                        }
                    }
                    .buttonStyle(PrimaryButtonStyle(color: BackendKind.openMausBot.brandColor))
                    .disabled(store.linking)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(statusColor.opacity(0.08))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(statusColor.opacity(0.22), lineWidth: 1)
                )

                // 已发现目标快捷选择
                if !store.targets.isEmpty {
                    FieldBlock(label: "已发现的机器人与频道", badge: "\(store.targets.count) 个可用") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(store.targets) { target in
                                    let selected = profile.target == target.id && profile.targetType == target.type
                                    Button {
                                        profile.target = target.id
                                        profile.targetType = target.type
                                        store.save()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: target.type == .room ? "number" : "person.crop.circle.fill")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(selected ? .white : BackendKind.openMausBot.brandColor)
                                            Text(target.name)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(selected ? .white : .primary)
                                        }
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6.5)
                                        .background(
                                            Capsule()
                                                .fill(selected ? BackendKind.openMausBot.brandColor : AppTheme.inputBackground)
                                        )
                                        .overlay(
                                            Capsule()
                                                .strokeBorder(
                                                    selected ? Color.clear : AppTheme.inputBorder,
                                                    lineWidth: 1
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    FieldBlock(label: "目标格式") {
                        Picker("", selection: $profile.targetType) {
                            ForEach(TargetType.allCases) { type in
                                Text(type.title).tag(type)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .frame(maxWidth: 260)

                    FieldBlock(label: "机器人或频道标识") {
                        ModernTextField(
                            placeholder: "输入名称、机器人 ID 或频道 ID",
                            text: $profile.target,
                            monospaced: profile.targetType != .name,
                            accent: BackendKind.openMausBot.brandColor
                        )
                    }
                }
            }
        }
    }

    private func cliCard(_ option: AgentCLI) -> some View {
        let detected = store.detectedCLIs[option.kind]
        let installing = store.installingCLIs.contains(option.kind)
        let color = option.kind.brandColor

        return SurfaceCard(
            title: "\(option.kind.title) 配置",
            subtitle: "使用本机 CLI 的登录状态，运行模式为\(option.mode)。",
            icon: option.kind.filledIcon,
            iconColor: color
        ) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(detected.map { "已检测到 \($0.version)" }
                        ?? (store.scanningCLIs ? "正在检测…" : "未检测到"))
                        .foregroundStyle(detected == nil ? Color.secondary : AppTheme.success)
                    Spacer()
                    Button("重新检测") { Task { await store.refreshCLIs() } }
                        .buttonStyle(SecondaryButtonStyle())
                        .disabled(store.scanningCLIs)
                    if detected == nil, option.package != nil {
                        Button(installing ? "安装中…" : "安装 CLI") {
                            Task { await store.installCLI(option) }
                        }
                        .buttonStyle(SecondaryButtonStyle(tint: color))
                        .disabled(installing || store.scanningCLIs)
                    }
                    Link("官方安装说明", destination: option.guide)
                }

                FieldBlock(label: "可执行文件路径", badge: "可选") {
                    HStack(spacing: 8) {
                        ModernTextField(
                            placeholder: detected?.path ?? "留空时使用自动检测路径",
                            text: $profile.executable,
                            monospaced: true,
                            accent: color
                        )
                        .accessibilityLabel("可执行文件路径")
                        Button("浏览…") {
                            pickFile(directoriesOnly: false) { profile.executable = $0 }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    FieldBlock(label: "指定模型", badge: "可选") {
                        ModernTextField(
                            placeholder: "留空则使用 CLI 默认模型",
                            text: $profile.target,
                            monospaced: true,
                            accent: color
                        )
                        .accessibilityLabel("指定模型")
                    }

                    FieldBlock(label: "工作目录", badge: "可选") {
                        HStack(spacing: 8) {
                            ModernTextField(
                                placeholder: "默认使用应用工作目录",
                                text: $profile.workingDirectory,
                                monospaced: true,
                                accent: color
                            )
                            .accessibilityLabel("工作目录")
                            Button("选择…") {
                                pickFile(directoriesOnly: true) { profile.workingDirectory = $0 }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }
                }

                FieldBlock(label: "终端登录", hint: "如 CLI 要求信任工作目录，请在目标目录交互启动并确认。") {
                    Text(option.setupCommand(executable: profile.executable.trimmed.isEmpty
                        ? detected?.path : profile.executable.trimmed))
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var customCLICard: some View {
        SurfaceCard(
            title: "自定义 CLI 参数",
            subtitle: "调用任意本地脚本或命令行工具，程序标准输出将作为回复发送给用户。",
            icon: "terminal.fill",
            iconColor: BackendKind.custom.brandColor
        ) {
            VStack(alignment: .leading, spacing: 14) {
                FieldBlock(label: "可执行文件路径") {
                    HStack(spacing: 8) {
                        ModernTextField(
                            placeholder: "/opt/homebrew/bin/your-agent",
                            text: $profile.executable,
                            monospaced: true,
                            accent: BackendKind.custom.brandColor
                        )
                        Button("浏览…") {
                            pickFile(directoriesOnly: false) { profile.executable = $0 }
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                }

                HStack(alignment: .top, spacing: 14) {
                    FieldBlock(label: "工作目录", badge: "可选") {
                        HStack(spacing: 8) {
                            ModernTextField(
                                placeholder: "默认使用应用工作目录",
                                text: $profile.workingDirectory,
                                monospaced: true,
                                accent: BackendKind.custom.brandColor
                            )
                            Button("选择…") {
                                pickFile(directoriesOnly: true) { profile.workingDirectory = $0 }
                            }
                            .buttonStyle(SecondaryButtonStyle())
                        }
                    }

                    FieldBlock(label: "消息传入方式") {
                        Picker("", selection: $profile.inputMode) {
                            ForEach(InputMode.allCases) { input in
                                Text(input.title).tag(input)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    .frame(maxWidth: 230)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("命令参数（每行一项）")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.primary.opacity(0.88))

                        Spacer()

                        if profile.inputMode == .arg {
                            Button {
                                if profile.arguments.isEmpty || profile.arguments.hasSuffix("\n") {
                                    profile.arguments += "{prompt}"
                                } else {
                                    profile.arguments += "\n{prompt}"
                                }
                            } label: {
                                Label("插入 {prompt}", systemImage: "plus.circle.fill")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(BackendKind.custom.brandColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    TextEditor(text: $profile.arguments)
                        .font(.system(size: 12.5, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .frame(minHeight: 105)
                        .background(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .fill(AppTheme.inputBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                                .strokeBorder(AppTheme.inputBorder, lineWidth: 1)
                        )
                        .accessibilityLabel("命令参数")

                    if profile.inputMode == .arg {
                        Text("使用 {prompt} 占位符接收平台发来的用户消息内容。")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    // MARK: - 卡片 3：已关联渠道

    private var boundChannelsCard: some View {
        SurfaceCard(
            title: "关联的消息渠道",
            subtitle: "以下渠道正在使用此 AI 后端处理收到的消息。",
            icon: "link",
            iconColor: AppTheme.info
        ) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(boundChannels) { channel in
                        let status = store.statuses[channel.id] ?? "未启动"
                        HStack(spacing: 8) {
                            SquircleIconBadge(
                                systemImage: channel.platform.filledIcon,
                                gradient: channel.platform.brandGradient,
                                size: 24,
                                iconScale: 0.45
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(channel.name.isEmpty ? "未命名渠道" : channel.name)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Text(channel.platform.title)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                            }
                            StatusPulseDot(state: ConnectionVisualState(status: status), size: 6)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(AppTheme.inputBackground)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
                        )
                    }
                }
            }
        }
    }

    // MARK: - 系统文件/目录选择器

    private func pickFile(directoriesOnly: Bool, onPicked: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = !directoriesOnly
        panel.canChooseDirectories = directoriesOnly
        panel.allowsMultipleSelection = false
        panel.prompt = directoriesOnly ? "选择目录" : "选择可执行文件"
        if panel.runModal() == .OK, let url = panel.url {
            onPicked(url.path)
        }
    }
}

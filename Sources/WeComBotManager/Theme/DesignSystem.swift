import AppKit
import SwiftUI

// MARK: - 自适应色彩与设计规范

enum AppTheme {
    /// 创建同时适配浅色与深色模式的动态颜色
    static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let match = appearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua ? dark : light
        })
    }

    static func rgb(_ r: Double, _ g: Double, _ b: Double, alpha: Double = 1.0) -> NSColor {
        NSColor(srgbRed: r / 255.0, green: g / 255.0, blue: b / 255.0, alpha: alpha)
    }

    /// 品牌主色（与 App 图标一致的翡翠青绿）
    static let brandPrimary = adaptive(
        light: rgb(5, 150, 105),
        dark: rgb(16, 185, 129)
    )
    static let brandSecondary = adaptive(
        light: rgb(13, 148, 136),
        dark: rgb(20, 184, 166)
    )
    static let brandGradient = LinearGradient(
        colors: [
            Color(nsColor: rgb(16, 185, 129)),
            Color(nsColor: rgb(6, 128, 102))
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    /// 画布与卡片层级表面色
    static let canvasBackground = adaptive(
        light: rgb(244, 246, 249),
        dark: rgb(20, 22, 26)
    )
    static let sidebarBackground = adaptive(
        light: rgb(238, 241, 245),
        dark: rgb(24, 26, 31)
    )
    static let cardBackground = adaptive(
        light: rgb(255, 255, 255),
        dark: rgb(30, 33, 39)
    )
    static let cardElevated = adaptive(
        light: rgb(248, 250, 252),
        dark: rgb(38, 42, 50)
    )
    static let inputBackground = adaptive(
        light: rgb(245, 247, 250),
        dark: rgb(21, 23, 28)
    )

    /// 边框与分割线
    static let cardBorder = adaptive(
        light: rgb(15, 23, 42, alpha: 0.07),
        dark: rgb(255, 255, 255, alpha: 0.08)
    )
    static let subtleBorder = adaptive(
        light: rgb(15, 23, 42, alpha: 0.05),
        dark: rgb(255, 255, 255, alpha: 0.05)
    )
    static let inputBorder = adaptive(
        light: rgb(15, 23, 42, alpha: 0.11),
        dark: rgb(255, 255, 255, alpha: 0.11)
    )

    /// 语义状态色
    static let success = adaptive(light: rgb(5, 150, 105), dark: rgb(52, 211, 153))
    static let warning = adaptive(light: rgb(217, 119, 6), dark: rgb(251, 191, 36))
    static let danger = adaptive(light: rgb(220, 38, 38), dark: rgb(248, 113, 113))
    static let info = adaptive(light: rgb(37, 99, 235), dark: rgb(96, 165, 250))

    /// 日志终端深色面板
    static let terminalSurface = Color(nsColor: rgb(16, 18, 23))
    static let terminalHeader = Color(nsColor: rgb(23, 26, 33))
    static let terminalBorder = Color.white.opacity(0.08)

    /// 卡片阴影
    static let cardShadowColor = adaptive(
        light: rgb(15, 23, 42, alpha: 0.05),
        dark: rgb(0, 0, 0, alpha: 0.28)
    )

    static let cardRadius: CGFloat = 14
    static let controlRadius: CGFloat = 9
    static let contentMaxWidth: CGFloat = 820
}

// MARK: - 平台与后端视觉语义扩展

extension ChannelPlatform {
    var brandColor: Color {
        switch self {
        case .wecom: Color(nsColor: AppTheme.rgb(36, 126, 245))
        case .weixin: Color(nsColor: AppTheme.rgb(7, 193, 96))
        case .feishu: Color(nsColor: AppTheme.rgb(0, 196, 178))
        case .telegram: Color(nsColor: AppTheme.rgb(41, 168, 234))
        case .slack: Color(nsColor: AppTheme.rgb(224, 30, 90))
        }
    }

    var brandGradient: LinearGradient {
        let colors: [Color]
        switch self {
        case .wecom:
            colors = [Color(nsColor: AppTheme.rgb(59, 146, 255)), Color(nsColor: AppTheme.rgb(22, 98, 214))]
        case .weixin:
            colors = [Color(nsColor: AppTheme.rgb(30, 211, 110)), Color(nsColor: AppTheme.rgb(2, 138, 76))]
        case .feishu:
            colors = [Color(nsColor: AppTheme.rgb(0, 214, 185)), Color(nsColor: AppTheme.rgb(45, 114, 255))]
        case .telegram:
            colors = [Color(nsColor: AppTheme.rgb(56, 189, 248)), Color(nsColor: AppTheme.rgb(25, 132, 204))]
        case .slack:
            colors = [Color(nsColor: AppTheme.rgb(236, 54, 114)), Color(nsColor: AppTheme.rgb(142, 29, 98))]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var filledIcon: String {
        switch self {
        case .wecom: "bubble.left.and.bubble.right.fill"
        case .weixin: "bubble.left.and.bubble.right.fill"
        case .feishu: "paperplane.fill"
        case .telegram: "paperplane.circle.fill"
        case .slack: "number"
        }
    }

    var shortDescription: String {
        switch self {
        case .wecom: "企业微信智能机器人长连接"
        case .weixin: "个人微信 iLink 扫码与长轮询"
        case .feishu: "飞书应用事件长连接订阅"
        case .telegram: "BotFather 主动轮询接入"
        case .slack: "Socket Mode 工作区实时连接"
        }
    }
}

extension BackendKind {
    var brandColor: Color {
        switch self {
        case .openMausBot: Color(nsColor: AppTheme.rgb(16, 185, 129))
        case .codex: Color(nsColor: AppTheme.rgb(99, 102, 241))
        case .claude: Color(nsColor: AppTheme.rgb(198, 106, 73))
        case .gemini: Color(nsColor: AppTheme.rgb(67, 116, 247))
        case .opencode: Color(nsColor: AppTheme.rgb(20, 154, 139))
        case .cursor: Color(nsColor: AppTheme.rgb(100, 116, 139))
        case .custom: Color(nsColor: AppTheme.rgb(245, 158, 11))
        }
    }

    var brandGradient: LinearGradient {
        let colors: [Color]
        switch self {
        case .openMausBot:
            colors = [Color(nsColor: AppTheme.rgb(16, 185, 129)), Color(nsColor: AppTheme.rgb(5, 122, 85))]
        case .codex:
            colors = [Color(nsColor: AppTheme.rgb(129, 140, 248)), Color(nsColor: AppTheme.rgb(79, 70, 229))]
        case .claude, .gemini, .opencode, .cursor:
            colors = [brandColor.opacity(0.8), brandColor]
        case .custom:
            colors = [Color(nsColor: AppTheme.rgb(251, 191, 36)), Color(nsColor: AppTheme.rgb(217, 119, 6))]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var filledIcon: String {
        switch self {
        case .openMausBot: "sparkles"
        case .codex: "chevron.left.forwardslash.chevron.right"
        case .claude, .gemini, .opencode, .cursor: icon
        case .custom: "terminal.fill"
        }
    }

    var shortDescription: String {
        switch self {
        case .openMausBot: "复用桌面端机器人或频道"
        case .codex: "使用本机 Codex CLI，执行权限按渠道设置"
        case .claude, .gemini, .opencode: "使用本机 CLI 计划模式"
        case .cursor: "使用本机 CLI Ask 模式"
        case .custom: "接入自定义命令行与脚本"
        }
    }
}

extension ChannelAccess {
    var icon: String {
        switch self {
        case .everyone: "globe.asia.australia.fill"
        case .allowlist: "person.badge.shield.checkmark.fill"
        case .disabled: "pause.circle.fill"
        }
    }

    var shortTitle: String {
        switch self {
        case .everyone: "所有用户"
        case .allowlist: "指定白名单"
        case .disabled: "暂停 AI"
        }
    }

    var subtitle: String {
        switch self {
        case .everyone: "所有人发消息均可调用 AI"
        case .allowlist: "仅放行名单内成员的请求"
        case .disabled: "保持在线并回复维护提示语"
        }
    }

    var tint: Color {
        switch self {
        case .everyone: AppTheme.brandPrimary
        case .allowlist: AppTheme.info
        case .disabled: AppTheme.warning
        }
    }
}

// MARK: - 连接状态视觉映射

enum ConnectionVisualState {
    case connected
    case transitioning
    case failed
    case idle

    init(status: String) {
        if status == "已连接" {
            self = .connected
        } else if ["连接中", "正在重连", "正在停止"].contains(status) {
            self = .transitioning
        } else if status.contains("失败") || status.contains("退出") {
            self = .failed
        } else {
            self = .idle
        }
    }

    var color: Color {
        switch self {
        case .connected: AppTheme.success
        case .transitioning: AppTheme.warning
        case .failed: AppTheme.danger
        case .idle: Color.secondary
        }
    }

    var shouldPulse: Bool {
        self == .connected || self == .transitioning
    }
}

// MARK: - 通用视觉组件

/// 圆角渐变图标徽章（Squircle Badge）
struct SquircleIconBadge: View {
    let systemImage: String
    let gradient: LinearGradient
    var size: CGFloat = 36
    var iconScale: CGFloat = 0.44
    var shadowColor: Color = .clear

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(gradient)
                .overlay(
                    RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                        .strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.38), .white.opacity(0.04)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                )
            Image(systemName: systemImage)
                .font(.system(size: size * iconScale, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.16), radius: 2, y: 1)
        }
        .frame(width: size, height: size)
        .shadow(color: shadowColor.opacity(0.32), radius: 8, y: 4)
    }
}

/// 呼吸状态圆点
struct StatusPulseDot: View {
    let state: ConnectionVisualState
    var size: CGFloat = 8
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if state.shouldPulse {
                Circle()
                    .fill(state.color.opacity(0.32))
                    .frame(width: size * 2.1, height: size * 2.1)
                    .scaleEffect(pulsing ? 1.15 : 0.72)
                    .opacity(pulsing ? 0.15 : 0.7)
                    .animation(.easeInOut(duration: 1.5).repeatForever(autoreverses: true), value: pulsing)
            }
            Circle()
                .fill(state.color)
                .frame(width: size, height: size)
        }
        .frame(width: size * 1.8, height: size * 1.8)
        .onAppear {
            if state.shouldPulse {
                pulsing = true
            }
        }
        .onChange(of: state.shouldPulse) { _, active in
            pulsing = active
        }
    }
}

/// 胶囊状态标签
struct StatusPillBadge: View {
    let status: String
    var compact: Bool = false

    private var visual: ConnectionVisualState { ConnectionVisualState(status: status) }

    var body: some View {
        HStack(spacing: compact ? 4 : 6) {
            StatusPulseDot(state: visual, size: compact ? 6 : 7)
            Text(status)
                .font(.system(size: compact ? 11 : 12, weight: .medium))
                .foregroundStyle(visual == .idle ? Color.secondary : visual.color)
        }
        .padding(.horizontal, compact ? 7 : 10)
        .padding(.vertical, compact ? 3 : 4)
        .background(
            Capsule(style: .continuous)
                .fill(visual == .idle ? Color.secondary.opacity(0.10) : visual.color.opacity(0.14))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(visual == .idle ? Color.secondary.opacity(0.16) : visual.color.opacity(0.28), lineWidth: 0.75)
        )
    }
}

/// C 端分层卡片容器
struct SurfaceCard<HeaderTrailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var iconColor: Color = AppTheme.brandPrimary
    @ViewBuilder var headerTrailing: HeaderTrailing
    @ViewBuilder var content: Content

    init(
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        iconColor: Color = AppTheme.brandPrimary,
        @ViewBuilder headerTrailing: () -> HeaderTrailing,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.iconColor = iconColor
        self.headerTrailing = headerTrailing()
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 10) {
                if let icon {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(iconColor.opacity(0.14))
                        Image(systemName: icon)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(iconColor)
                    }
                    .frame(width: 26, height: 26)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 12)
                headerTrailing
            }

            content
        }
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .fill(AppTheme.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.cardRadius, style: .continuous)
                .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
        )
        .shadow(color: AppTheme.cardShadowColor, radius: 10, y: 3)
    }
}

extension SurfaceCard where HeaderTrailing == EmptyView {
    init(
        title: String,
        subtitle: String? = nil,
        icon: String? = nil,
        iconColor: Color = AppTheme.brandPrimary,
        @ViewBuilder content: () -> Content
    ) {
        self.init(
            title: title,
            subtitle: subtitle,
            icon: icon,
            iconColor: iconColor,
            headerTrailing: { EmptyView() },
            content: content
        )
    }
}

/// 垂直标签字段容器（替代系统设置右对齐表单）
struct FieldBlock<Control: View>: View {
    let label: String
    var hint: String? = nil
    var badge: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.secondary.opacity(0.12)))
                }
                Spacer()
            }
            control
            if let hint, !hint.isEmpty {
                Text(hint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 现代圆角文本输入框
struct ModernTextField: View {
    let placeholder: String
    @Binding var text: String
    var monospaced: Bool = false
    var accent: Color = AppTheme.brandPrimary
    @FocusState private var focused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.secondary.opacity(0.65)))
            .textFieldStyle(.plain)
            .font(monospaced ? .system(size: 13, design: .monospaced) : .system(size: 13))
            .focused($focused)
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                    .fill(AppTheme.inputBackground)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                    .strokeBorder(focused ? accent.opacity(0.85) : AppTheme.inputBorder, lineWidth: focused ? 1.5 : 1)
            )
            .animation(.easeOut(duration: 0.14), value: focused)
    }
}

/// 支持显示/隐藏与一键复制的密钥输入框
struct ModernSecretField: View {
    let placeholder: String
    @Binding var text: String
    var accent: Color = AppTheme.brandPrimary
    @State private var revealed = false
    @State private var copied = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if revealed {
                    TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(.secondary.opacity(0.65)))
                } else {
                    SecureField("", text: $text, prompt: Text(placeholder).foregroundStyle(.secondary.opacity(0.65)))
                }
            }
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: .monospaced))
            .focused($focused)

            if !text.isEmpty {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                        copied = false
                    }
                } label: {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(copied ? AppTheme.success : .secondary)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(copied ? "已复制" : "复制")
            }

            Button {
                revealed.toggle()
            } label: {
                Image(systemName: revealed ? "eye.slash" : "eye")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(revealed ? "隐藏内容" : "显示内容")
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                .fill(AppTheme.inputBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                .strokeBorder(focused ? accent.opacity(0.85) : AppTheme.inputBorder, lineWidth: focused ? 1.5 : 1)
        )
        .animation(.easeOut(duration: 0.14), value: focused)
    }
}

/// 可选卡片控件（用于后端类型 / 访问权限可视化单选）
struct SelectableOptionCard: View {
    let title: String
    let subtitle: String
    let icon: String
    let accent: Color
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(selected ? accent.opacity(0.18) : Color.secondary.opacity(0.10))
                        Image(systemName: icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(selected ? accent : .secondary)
                    }
                    .frame(width: 30, height: 30)

                    Spacer()

                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15))
                        .foregroundStyle(selected ? accent : Color.secondary.opacity(0.35))
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? accent.opacity(0.08) : (hovering ? AppTheme.cardElevated : AppTheme.inputBackground.opacity(0.75)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? accent.opacity(0.75) : (hovering ? AppTheme.inputBorder : AppTheme.subtleBorder),
                        lineWidth: selected ? 1.5 : 1
                    )
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

// MARK: - 现代按钮样式

struct PrimaryButtonStyle: ButtonStyle {
    var color: Color = AppTheme.brandPrimary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color, color.opacity(0.84)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                            .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
                    )
            )
            .shadow(color: isEnabled ? color.opacity(configuration.isPressed ? 0.15 : 0.28) : .clear, radius: 6, y: 2)
            .opacity(isEnabled ? (configuration.isPressed ? 0.92 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    var tint: Color? = nil
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(tint ?? .primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                    .fill(tint?.opacity(0.10) ?? AppTheme.cardElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: AppTheme.controlRadius, style: .continuous)
                    .strokeBorder(tint?.opacity(0.26) ?? AppTheme.inputBorder, lineWidth: 1)
            )
            .opacity(isEnabled ? (configuration.isPressed ? 0.84 : 1.0) : 0.45)
            .scaleEffect(configuration.isPressed ? 0.98 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// 悬浮提示条（Toast）
struct FloatingNoticeToast: View {
    let message: String
    let level: NoticeLevel
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: level.icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(level.color)

            Text(message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .textSelection(.enabled)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.secondary.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 10)
        .background(.ultraThickMaterial, in: Capsule(style: .continuous))
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(level.color.opacity(0.32), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 16, y: 6)
    }
}

/// 通知级别（决定 Toast 语义色与图标）
enum NoticeLevel {
    case info
    case success
    case warning
    case error

    static func infer(from message: String) -> NoticeLevel {
        if message.contains("失败") || message.contains("错误") || message.contains("无法") || message.contains("未通过") {
            return .error
        }
        if message.contains("通过") || message.contains("已保存") || message.contains("已绑定") || message.contains("已清空") {
            return .success
        }
        if message.contains("仍有渠道绑定") || message.contains("请先") {
            return .warning
        }
        return .info
    }

    var icon: String {
        switch self {
        case .info: "info.circle.fill"
        case .success: "checkmark.circle.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .error: "xmark.octagon.fill"
        }
    }

    var color: Color {
        switch self {
        case .info: AppTheme.info
        case .success: AppTheme.success
        case .warning: AppTheme.warning
        case .error: AppTheme.danger
        }
    }
}

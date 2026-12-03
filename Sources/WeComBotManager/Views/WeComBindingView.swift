import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct WeComBindingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flow = WeComBinding()
    let onBound: (String, String) -> Void

    private var currentStep: Int {
        if flow.authorizationURL != nil { return 2 }
        if flow.isRunning { return 1 }
        return 0
    }

    var body: some View {
        VStack(spacing: 20) {
            // 顶部品牌标识
            VStack(spacing: 10) {
                SquircleIconBadge(
                    systemImage: "qrcode.viewfinder",
                    gradient: ChannelPlatform.wecom.brandGradient,
                    size: 50,
                    iconScale: 0.48,
                    shadowColor: ChannelPlatform.wecom.brandColor
                )

                Text("扫码新建企微智能机器人")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.primary)

                Text("使用手机企业微信扫码确认，系统将自动创建机器人并写入凭证。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // 三步指引条
            HStack(spacing: 6) {
                StepChip(number: 1, title: "生成二维码", active: currentStep >= 1, completed: currentStep >= 2)
                stepDivider
                StepChip(number: 2, title: "手机扫码确认", active: currentStep == 2, completed: false)
                stepDivider
                StepChip(number: 3, title: "自动写入凭证", active: false, completed: false)
            }

            // 二维码展示卡片
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(AppTheme.inputBackground)
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(AppTheme.cardBorder, lineWidth: 1)
                    )

                if let url = flow.authorizationURL, let image = qrImage(url) {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 204, height: 204)
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.white)
                                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
                        )
                        .accessibilityLabel("企业微信授权二维码")
                        .transition(.scale(scale: 0.94).combined(with: .opacity))
                } else if flow.isRunning {
                    VStack(spacing: 14) {
                        ProgressView()
                            .controlSize(.regular)
                        Text("正在向企业微信请求授权码…")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "qrcode")
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(ChannelPlatform.wecom.brandColor.opacity(0.45))
                        Text("点击下方按钮生成专属授权二维码")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(width: 256, height: 256)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: flow.authorizationURL != nil)

            // 状态提示条
            HStack(spacing: 7) {
                Image(systemName: flow.authorizationURL != nil ? "iphone.radiowaves.left.and.right" : "info.circle.fill")
                    .font(.system(size: 12.5))
                    .foregroundStyle(ChannelPlatform.wecom.brandColor)
                Text(flow.status)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(AppTheme.inputBackground))

            Divider().overlay(AppTheme.subtleBorder)

            // 底部按钮栏
            HStack(spacing: 10) {
                if let url = flow.authorizationURL {
                    Link(destination: url) {
                        Label("浏览器打开", systemImage: "safari")
                    }
                    .buttonStyle(SecondaryButtonStyle(tint: ChannelPlatform.wecom.brandColor))
                }

                Spacer()

                Button("关闭") { dismiss() }
                    .buttonStyle(SecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)

                if !flow.isRunning {
                    Button {
                        flow.start(onBound: onBound)
                    } label: {
                        Label("获取二维码", systemImage: "qrcode")
                    }
                    .buttonStyle(PrimaryButtonStyle(color: ChannelPlatform.wecom.brandColor))
                }
            }
        }
        .padding(26)
        .frame(width: 440)
        .background(AppTheme.cardBackground)
        .onDisappear { flow.stop() }
    }

    private var stepDivider: some View {
        Rectangle()
            .fill(AppTheme.inputBorder)
            .frame(width: 14, height: 1)
    }

    private func qrImage(_ url: URL) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

private struct StepChip: View {
    let number: Int
    let title: String
    let active: Bool
    let completed: Bool

    var body: some View {
        HStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(completed ? AppTheme.success : (active ? ChannelPlatform.wecom.brandColor : Color.secondary.opacity(0.18)))
                if completed {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text("\(number)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(active ? .white : .secondary)
                }
            }
            .frame(width: 16, height: 16)

            Text(title)
                .font(.system(size: 11, weight: active || completed ? .semibold : .regular))
                .foregroundStyle(active || completed ? .primary : .secondary)
        }
    }
}

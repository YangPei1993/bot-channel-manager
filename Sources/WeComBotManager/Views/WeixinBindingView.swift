import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct WeixinBindingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flow = WeixinBinding()
    @State private var pin = ""
    let onBound: (WeixinCredentials) -> Void

    var body: some View {
        VStack(spacing: 18) {
            SquircleIconBadge(systemImage: "qrcode.viewfinder", gradient: ChannelPlatform.weixin.brandGradient,
                              size: 50, iconScale: 0.48)
            Text("绑定个人微信").font(.title2.bold())
            Text("使用你自己的手机微信扫描二维码并确认授权。")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(AppTheme.inputBackground)
                if let content = flow.qrContent, let image = qrImage(content) {
                    Image(nsImage: image)
                        .interpolation(.none).resizable().scaledToFit()
                        .frame(width: 218, height: 218)
                        .padding(12).background(.white)
                        .accessibilityLabel("个人微信绑定二维码")
                } else if flow.running {
                    ProgressView().controlSize(.large)
                } else {
                    Image(systemName: "qrcode").font(.system(size: 48)).foregroundStyle(.secondary)
                }
            }
            .frame(width: 258, height: 258)

            Text(flow.status)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            if flow.needsPIN {
                HStack {
                    TextField("手机微信显示的数字", text: $pin)
                        .textFieldStyle(.roundedBorder)
                    Button("确认") {
                        flow.submitPIN(pin)
                        pin = ""
                    }
                    .disabled(pin.range(of: #"^\d{4,12}$"#, options: .regularExpression) == nil)
                }
            }
            Divider()
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                if !flow.running {
                    Button("重新获取二维码") { flow.start(onBound: onBound) }
                        .buttonStyle(.borderedProminent)
                        .tint(ChannelPlatform.weixin.brandColor)
                }
            }
        }
        .padding(26)
        .frame(width: 440)
        .task { flow.start(onBound: onBound) }
        .onDisappear { flow.stop() }
    }

    private func qrImage(_ content: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(content.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

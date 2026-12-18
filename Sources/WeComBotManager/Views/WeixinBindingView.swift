import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct WeixinBindingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flow = WeixinBinding()
    @State private var pin = ""
    @State private var owner = WeixinBindingOwner.myself
    @State private var copiedQR = false
    let onBound: (WeixinCredentials) -> Void

    var body: some View {
        VStack(spacing: 18) {
            SquircleIconBadge(systemImage: "qrcode.viewfinder", gradient: ChannelPlatform.weixin.brandGradient,
                              size: 50, iconScale: 0.48)
            Text("绑定个人微信").font(.title2.bold())
            Picker("绑定对象", selection: $owner) {
                ForEach(WeixinBindingOwner.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .disabled(flow.running)

            Text(owner == .friend ? "你先实名授权，再由好友扫码绑定其微信。" : "使用自己的手机微信扫码并确认授权。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(AppTheme.inputBackground)
                if let content = flow.qrContent, let image = qrImage(content) {
                    Image(nsImage: image)
                        .interpolation(.none).resizable().scaledToFit()
                        .frame(width: 218, height: 218)
                        .padding(12).background(.white)
                        .accessibilityLabel(flow.awaitingOwnerAuthorization ? "微信实名授权二维码" : "个人微信绑定二维码")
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
            if flow.running && flow.owner == .friend && !flow.awaitingOwnerAuthorization,
               let content = flow.qrContent, let image = qrImage(content) {
                Button(copiedQR ? "已复制绑定码" : "复制好友绑定码") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.writeObjects([image])
                    copiedQR = true
                }
                .buttonStyle(.bordered)
            }
            if flow.needsPIN {
                HStack {
                    TextField(owner == .friend ? "好友微信显示的数字" : "手机微信显示的数字", text: $pin)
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
                    Button("获取二维码") { flow.start(owner: owner, onBound: onBound) }
                        .buttonStyle(.borderedProminent)
                        .tint(ChannelPlatform.weixin.brandColor)
                }
            }
        }
        .padding(26)
        .frame(width: 440)
        .onChange(of: flow.qrContent) { _, _ in copiedQR = false }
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

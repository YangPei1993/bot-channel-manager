import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct WeComBindingView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var flow = WeComBinding()
    let onBound: (String, String) -> Void

    var body: some View {
        VStack(spacing: 16) {
            Text("扫码新建企微机器人").font(.title3.bold())
            Text("请用企业微信扫码。你在手机上确认后，企微会创建一个智能机器人。")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if let url = flow.authorizationURL, let image = qrImage(url) {
                Image(nsImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 212, height: 212)
                    .padding(14)
                    .background(.white)
                    .accessibilityLabel("企业微信授权二维码")
            } else if flow.isRunning {
                ProgressView()
                    .frame(height: 42)
            }
            Text(flow.status)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack {
                if let url = flow.authorizationURL {
                    Link("在浏览器打开", destination: url)
                }
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                if !flow.isRunning {
                    Button("获取二维码") { flow.start(onBound: onBound) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(28)
        .frame(width: 410)
        .onDisappear { flow.stop() }
    }

    private func qrImage(_ url: URL) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(url.absoluteString.utf8)
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}

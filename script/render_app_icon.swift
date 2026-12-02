import AppKit
import CoreGraphics
import Foundation

func color(_ code: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        red: CGFloat((code >> 16) & 255) / 255,
        green: CGFloat((code >> 8) & 255) / 255,
        blue: CGFloat(code & 255) / 255,
        alpha: alpha
    )
}

func gradient(
    _ context: CGContext,
    in path: CGPath,
    from start: CGPoint,
    to end: CGPoint,
    colors: [CGColor]
) {
    guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else {
        preconditionFailure("无法创建图标渐变")
    }
    context.saveGState()
    context.addPath(path)
    context.clip()
    context.drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    context.restoreGState()
}

func bubble(in rect: CGRect, tailOnRight: Bool) -> CGPath {
    let radius = rect.height * 0.38
    let path = CGMutablePath()
    let left = rect.minX
    let right = rect.maxX
    let top = rect.minY
    let bottom = rect.maxY
    path.move(to: CGPoint(x: left + radius, y: top))
    path.addLine(to: CGPoint(x: right - radius, y: top))
    path.addQuadCurve(to: CGPoint(x: right, y: top + radius), control: CGPoint(x: right, y: top))
    path.addLine(to: CGPoint(x: right, y: bottom - radius))
    path.addQuadCurve(to: CGPoint(x: right - radius, y: bottom), control: CGPoint(x: right, y: bottom))
    if tailOnRight {
        path.addLine(to: CGPoint(x: right - radius + 6, y: bottom))
        path.addQuadCurve(
            to: CGPoint(x: right - radius - 9, y: bottom + 48),
            control: CGPoint(x: right - radius + 2, y: bottom + 30)
        )
        path.addQuadCurve(
            to: CGPoint(x: right - radius - 78, y: bottom),
            control: CGPoint(x: right - radius - 22, y: bottom + 63)
        )
    } else {
        path.addLine(to: CGPoint(x: left + radius + 64, y: bottom))
        path.addQuadCurve(
            to: CGPoint(x: left + radius - 2, y: bottom + 55),
            control: CGPoint(x: left + radius + 18, y: bottom + 52)
        )
        path.addQuadCurve(
            to: CGPoint(x: left + radius - 9, y: bottom - 3),
            control: CGPoint(x: left + radius - 18, y: bottom + 57)
        )
    }
    path.addQuadCurve(to: CGPoint(x: left, y: bottom - radius), control: CGPoint(x: left, y: bottom))
    path.addLine(to: CGPoint(x: left, y: top + radius))
    path.addQuadCurve(to: CGPoint(x: left + radius, y: top), control: CGPoint(x: left, y: top))
    path.closeSubpath()
    return path
}

func render(_ size: Int) throws -> Data {
    guard let context = CGContext(
        data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        throw CocoaError(.fileWriteUnknown)
    }
    let scale = CGFloat(size) / 1024
    context.translateBy(x: 0, y: CGFloat(size))
    context.scaleBy(x: scale, y: -scale)

    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 182, cornerHeight: 182, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14 * scale), blur: 28 * scale, color: color(0x072F29, alpha: 0.36))
    context.setFillColor(color(0x087560))
    context.addPath(tile)
    context.fillPath()
    context.restoreGState()
    gradient(context, in: tile, from: CGPoint(x: 164, y: 108), to: CGPoint(x: 862, y: 938),
             colors: [color(0x22A879), color(0x08775C), color(0x034C48)])
    context.setStrokeColor(color(0xC6FFE6, alpha: 0.27))
    context.setLineWidth(3)
    context.addPath(tile)
    context.strokePath()

    let rear = bubble(in: CGRect(x: 402, y: 445, width: 396, height: 242), tailOnRight: true)
    gradient(context, in: rear, from: CGPoint(x: 430, y: 451), to: CGPoint(x: 720, y: 722),
             colors: [color(0x9BFFE5), color(0x48CFAD)])
    context.setStrokeColor(color(0x116D63, alpha: 0.52))
    context.setLineWidth(17)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: 638, y: 583))
    context.addLine(to: CGPoint(x: 710, y: 583))
    context.move(to: CGPoint(x: 618, y: 621))
    context.addLine(to: CGPoint(x: 692, y: 621))
    context.strokePath()

    let front = bubble(in: CGRect(x: 222, y: 272, width: 438, height: 289), tailOnRight: false)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10 * scale), blur: 17 * scale, color: color(0x02392F, alpha: 0.24))
    context.setFillColor(color(0xF4FFFC))
    context.addPath(front)
    context.fillPath()
    context.restoreGState()
    gradient(context, in: front, from: CGPoint(x: 360, y: 275), to: CGPoint(x: 510, y: 601),
             colors: [color(0xFFFFFF), color(0xD8F8ED)])

    context.setStrokeColor(color(0x057B64))
    context.setLineWidth(23)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.move(to: CGPoint(x: 343, y: 418))
    context.addLine(to: CGPoint(x: 416, y: 418))
    context.addQuadCurve(to: CGPoint(x: 450, y: 405), control: CGPoint(x: 436, y: 418))
    context.addLine(to: CGPoint(x: 483, y: 367))
    context.addQuadCurve(to: CGPoint(x: 506, y: 357), control: CGPoint(x: 491, y: 357))
    context.addLine(to: CGPoint(x: 536, y: 357))
    context.move(to: CGPoint(x: 416, y: 418))
    context.addQuadCurve(to: CGPoint(x: 450, y: 431), control: CGPoint(x: 436, y: 418))
    context.addLine(to: CGPoint(x: 483, y: 469))
    context.addQuadCurve(to: CGPoint(x: 506, y: 479), control: CGPoint(x: 491, y: 479))
    context.addLine(to: CGPoint(x: 536, y: 479))
    context.strokePath()

    context.setFillColor(color(0x057B64))
    for point in [CGPoint(x: 335, y: 418), CGPoint(x: 544, y: 357), CGPoint(x: 544, y: 479)] {
        context.fillEllipse(in: CGRect(x: point.x - 21, y: point.y - 21, width: 42, height: 42))
    }

    guard let image = context.makeImage(), let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return png
}

let fileManager = FileManager.default
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let work = fileManager.temporaryDirectory.appendingPathComponent("wecom-icon-\(UUID().uuidString)")
let iconset = work.appendingPathComponent("AppIcon.iconset")
try fileManager.createDirectory(at: iconset, withIntermediateDirectories: true)
defer { try? fileManager.removeItem(at: work) }

for size in [16, 32, 128, 256, 512] {
    for density in [1, 2] {
        let suffix = density == 2 ? "@2x" : ""
        let filename = "icon_\(size)x\(size)\(suffix).png"
        let data = try render(size * density)
        try data.write(to: iconset.appendingPathComponent(filename))
    }
}
if CommandLine.arguments.count > 2 {
    try render(256).write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}

let convert = Process()
convert.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
convert.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try convert.run()
convert.waitUntilExit()
guard convert.terminationStatus == 0 else { throw CocoaError(.fileWriteUnknown) }

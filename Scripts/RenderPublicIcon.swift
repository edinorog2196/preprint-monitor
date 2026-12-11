import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

guard CommandLine.arguments.count == 2 else { fatalError("Usage: RenderPublicIcon.swift output.iconset") }
let destination = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func render(_ pixels: Int, filename: String) {
    let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(pixels) / 1024
    context.scaleBy(x: scale, y: scale)

    let tile = CGPath(roundedRect: CGRect(x: 96, y: 100, width: 832, height: 832),
                      cornerWidth: 178, cornerHeight: 178, transform: nil)
    context.setShadow(offset: CGSize(width: 0, height: -19), blur: 30, color: CGColor(gray: 0, alpha: 0.26))
    context.setFillColor(red: 0.06, green: 0.20, blue: 0.35, alpha: 1)
    context.addPath(tile)
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)
    context.addPath(tile)
    context.clip()
    let colors = [
        CGColor(red: 0.27, green: 0.52, blue: 0.69, alpha: 1),
        CGColor(red: 0.05, green: 0.21, blue: 0.36, alpha: 1)
    ] as CFArray
    context.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!,
                               start: CGPoint(x: 160, y: 900), end: CGPoint(x: 848, y: 116),
                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    let sheet = CGMutablePath()
    sheet.move(to: CGPoint(x: 300, y: 734))
    sheet.addQuadCurve(to: CGPoint(x: 330, y: 765), control: CGPoint(x: 300, y: 765))
    sheet.addLine(to: CGPoint(x: 575, y: 765))
    sheet.addLine(to: CGPoint(x: 724, y: 616))
    sheet.addLine(to: CGPoint(x: 724, y: 295))
    sheet.addQuadCurve(to: CGPoint(x: 694, y: 264), control: CGPoint(x: 724, y: 264))
    sheet.addLine(to: CGPoint(x: 330, y: 264))
    sheet.addQuadCurve(to: CGPoint(x: 300, y: 295), control: CGPoint(x: 300, y: 264))
    sheet.closeSubpath()
    context.setShadow(offset: CGSize(width: 0, height: -18), blur: 29, color: CGColor(gray: 0, alpha: 0.34))
    context.setFillColor(red: 0.98, green: 0.97, blue: 0.93, alpha: 1)
    context.addPath(sheet)
    context.fillPath()
    context.setShadow(offset: .zero, blur: 0, color: nil)

    context.setFillColor(red: 0.75, green: 0.83, blue: 0.88, alpha: 1)
    context.move(to: CGPoint(x: 575, y: 765))
    context.addLine(to: CGPoint(x: 724, y: 616))
    context.addLine(to: CGPoint(x: 602, y: 616))
    context.addQuadCurve(to: CGPoint(x: 575, y: 643), control: CGPoint(x: 575, y: 616))
    context.closePath()
    context.fillPath()

    context.setLineCap(.round)
    context.setLineWidth(20)
    context.setStrokeColor(red: 0.30, green: 0.46, blue: 0.57, alpha: 1)
    for (y, end) in [(640.0, 517.0), (572.0, 641.0), (506.0, 550.0)] {
        context.move(to: CGPoint(x: 380, y: y))
        context.addLine(to: CGPoint(x: end, y: y))
    }
    context.strokePath()
    context.setStrokeColor(red: 0.76, green: 0.41, blue: 0.15, alpha: 1)
    context.setLineWidth(24)
    for (index, point) in [CGPoint(x: 381, y: 357), CGPoint(x: 461, y: 405),
                           CGPoint(x: 534, y: 379), CGPoint(x: 641, y: 453)].enumerated() {
        if index == 0 { context.move(to: point) }
        else { context.addLine(to: point) }
    }
    context.strokePath()

    let file = destination.appendingPathComponent(filename)
    let image = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(image, context.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(image))
}

for size in [16, 32, 128, 256, 512] {
    render(size, filename: "icon_\(size)x\(size).png")
    render(size * 2, filename: "icon_\(size)x\(size)@2x.png")
}

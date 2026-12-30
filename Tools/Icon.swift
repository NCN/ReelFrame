import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: rgb, components: [r, g, b, alpha])!
}

func icon(size: Int, at file: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let scale = CGFloat(size) / 1024
    ctx.scaleBy(x: scale, y: scale)
    let base = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                      cornerWidth: 192, cornerHeight: 192, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -16 * scale), blur: 28 * scale, color: color(0, 0, 0, 0.34))
    ctx.addPath(base)
    ctx.fillPath()
    ctx.restoreGState()
    ctx.addPath(base)
    ctx.clip()
    let colors = [color(0.18, 0.27, 0.32), color(0.07, 0.09, 0.13), color(0.09, 0.11, 0.16)]
    ctx.drawLinearGradient(CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: [0, 0.63, 1])!,
                           start: CGPoint(x: 230, y: 924), end: CGPoint(x: 780, y: 100),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    ctx.setLineWidth(12)
    ctx.addPath(base)
    ctx.setStrokeColor(color(1, 1, 1, 0.14))
    ctx.strokePath()
    ctx.setLineWidth(66)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(color(0.4, 0.94, 0.79))
    for x in [-1.0, 1.0] {
        for y in [-1.0, 1.0] {
            ctx.saveGState()
            ctx.translateBy(x: 512, y: 512)
            ctx.scaleBy(x: x, y: y)
            ctx.move(to: CGPoint(x: 76, y: 250))
            ctx.addLine(to: CGPoint(x: 117, y: 250))
            ctx.addArc(tangent1End: CGPoint(x: 194, y: 250), tangent2End: CGPoint(x: 194, y: 170), radius: 72)
            ctx.addLine(to: CGPoint(x: 194, y: 108))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }
    ctx.addEllipse(in: CGRect(x: 413, y: 413, width: 198, height: 198))
    ctx.clip()
    ctx.drawLinearGradient(CGGradient(colorsSpace: rgb,
                            colors: [color(1, 0.55, 0.48), color(1, 0.22, 0.30)] as CFArray, locations: nil)!,
                           start: CGPoint(x: 512, y: 611), end: CGPoint(x: 512, y: 413), options: [])
    let dest = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(dest))
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for dim in [16, 32, 128, 256, 512] {
    for factor in [1, 2] {
        let name = "icon_\(dim)x\(dim)" + (factor == 1 ? "" : "@2x") + ".png"
        icon(size: dim * factor, at: folder.appendingPathComponent(name))
    }
}

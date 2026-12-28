import AppKit

/// Shared artwork for the app bundle and the menu popover. Desktudio's
/// citron and olive reverse roles under Dark Aqua.
enum StillFrameLogo {
    static let olive = NSColor(srgbRed: 39/255, green: 60/255, blue: 35/255, alpha: 1)
    static let citron = NSColor(srgbRed: 239/255, green: 242/255, blue: 139/255, alpha: 1)

    static func image(side: Int, mask: Bool) -> CGImage {
        let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)

        let stroke: CGColor
        if mask {
            stroke = CGColor(gray: 1, alpha: 1)
        } else {
            // The standalone .icns fallback has to supply its own tile and padding.
            context.setFillColor(citron.cgColor)
            context.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824),
                                   cornerWidth: 186, cornerHeight: 186, transform: nil))
            context.fillPath()
            context.translateBy(x: 100, y: 100)
            context.scaleBy(x: 824 / 1024, y: 824 / 1024)
            stroke = olive.cgColor
        }
        context.setStrokeColor(stroke)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(76)
        for (x, sx) in [(CGFloat(218), CGFloat(1)), (806, -1)] {
            for (y, sy) in [(CGFloat(248), CGFloat(1)), (776, -1)] {
                context.move(to: CGPoint(x: x + sx * 165, y: y))
                context.addLine(to: CGPoint(x: x + sx * 78, y: y))
                context.addArc(tangent1End: CGPoint(x: x, y: y),
                               tangent2End: CGPoint(x: x, y: y + sy * 78), radius: 78)
                context.addLine(to: CGPoint(x: x, y: y + sy * 165))
            }
        }
        context.strokePath()
        context.setLineWidth(64)
        context.strokeEllipse(in: CGRect(x: 400, y: 400, width: 224, height: 224))
        return context.makeImage()!
    }
}

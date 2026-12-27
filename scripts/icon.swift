// Build-time vector artwork. No icon drawing code runs in DeskBox itself.
import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(
        srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}

func draw(_ context: CGContext) {
    func tile(
        _ rect: CGRect, _ radius: CGFloat, _ top: NSColor, _ bottom: NSColor,
        _ border: CGFloat, _ shadow: CGFloat
    ) {
        let path = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
        context.saveGState()
        context.setShadow(
            offset: CGSize(width: 0, height: -shadow / 2), blur: shadow,
            color: color(0x002A63, 0.32).cgColor)
        bottom.setFill()
        path.fill()
        context.restoreGState()
        NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -76)
        color(0xffffff, 0.62).setStroke()
        path.lineWidth = border
        path.stroke()
    }
    tile(
        CGRect(x: 100, y: 100, width: 824, height: 824), 186,
        color(0x3ECDEC), color(0x1941BD), 5, 25)
    for (angle, y, fill) in [(0.17, 381.0, 0x70ECDD), (-0.11, 348.0, 0xFFFFFF)] {
        context.saveGState()
        context.translateBy(x: 512, y: y + 173)
        context.rotate(by: angle)
        tile(
            CGRect(x: -224, y: -173, width: 448, height: 346), 46,
            color(fill), color(0xB7E7FF), 6, 30)
        context.restoreGState()
    }
    tile(
        CGRect(x: 224, y: 251, width: 576, height: 303), 74,
        color(0x96E9FF, 0.90), color(0x3B9AF9, 0.95), 9, 34)
    let handle = NSBezierPath(
        roundedRect: CGRect(x: 428, y: 432, width: 168, height: 34),
        xRadius: 17, yRadius: 17)
    color(0x1550B6).setFill()
    handle.fill()
}

for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let n = size * scale
        let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let graphics = NSGraphicsContext(bitmapImageRep: bitmap)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        let factor = CGFloat(n) / 1024
        graphics.cgContext.scaleBy(x: factor, y: factor)
        draw(graphics.cgContext)
        NSGraphicsContext.restoreGraphicsState()
        let suffix = scale == 2 ? "@2x" : ""
        let name = "icon_\(size)x\(size)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: folder.appending(path: name))
    }
}

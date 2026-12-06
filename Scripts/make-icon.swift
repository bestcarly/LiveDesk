// Renders the LiveDesk app icon into LiveDesk/Resources/Assets.xcassets/AppIcon.appiconset.
// Usage: swift Scripts/make-icon.swift
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let iconset = root.appendingPathComponent("LiveDesk/Resources/Assets.xcassets/AppIcon.appiconset")
let savers = root.appendingPathComponent("LiveDeskSaver")

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ stops: [(CGFloat, CGColor)]) -> CGGradient {
    CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map(\.1) as CFArray,
        locations: stops.map(\.0))!
}

/// Draws the artwork in a 1024-point square; `plate` adds the macOS rounded tile and its shadow.
func draw(in ctx: CGContext, plate: Bool) {
    let tile = plate ? CGRect(x: 100, y: 100, width: 824, height: 824) : CGRect(x: 0, y: 0, width: 1024, height: 1024)
    let tilePath = CGPath(
        roundedRect: tile, cornerWidth: plate ? 185 : 0, cornerHeight: plate ? 185 : 0, transform: nil)

    if plate {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0x000000, 0.32))
        ctx.addPath(tilePath)
        ctx.setFillColor(color(0x1B1464))
        ctx.fillPath()
        ctx.restoreGState()
    }

    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    // Dusk sky.
    ctx.drawLinearGradient(
        gradient([(0, color(0xFF9A5A)), (0.33, color(0xE0457B)), (0.68, color(0x6A2FB8)), (1, color(0x1B1E6E))]),
        start: CGPoint(x: tile.midX, y: tile.minY), end: CGPoint(x: tile.midX, y: tile.maxY), options: [])

    // Sun glow behind the hills.
    let sun = CGPoint(x: tile.minX + tile.width * 0.66, y: tile.minY + tile.height * 0.30)
    ctx.drawRadialGradient(
        gradient([(0, color(0xFFE7A8, 0.95)), (0.35, color(0xFFC06A, 0.55)), (1, color(0xFF9A5A, 0))]),
        startCenter: sun, startRadius: 0, endCenter: sun, endRadius: tile.width * 0.42, options: [])

    // Two layers of hills.
    func hills(_ points: [(CGFloat, CGFloat)], _ fill: CGColor) {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: tile.minX, y: tile.minY))
        path.addLine(to: CGPoint(x: tile.minX, y: tile.minY + tile.height * points[0].1))
        var index = 1
        while index + 1 < points.count {
            let control = points[index], end = points[index + 1]
            path.addQuadCurve(
                to: CGPoint(x: tile.minX + tile.width * end.0, y: tile.minY + tile.height * end.1),
                control: CGPoint(x: tile.minX + tile.width * control.0, y: tile.minY + tile.height * control.1))
            index += 2
        }
        path.addLine(to: CGPoint(x: tile.maxX, y: tile.minY))
        path.closeSubpath()
        ctx.addPath(path)
        ctx.setFillColor(fill)
        ctx.fillPath()
    }
    hills([(0, 0.26), (0.22, 0.40), (0.46, 0.25), (0.72, 0.10), (1, 0.30)], color(0x5A1F8E, 0.85))
    hills([(0, 0.12), (0.30, 0.26), (0.58, 0.13), (0.82, 0.02), (1, 0.16)], color(0x2A1466, 0.95))
    ctx.restoreGState()

    // Frosted display with a play mark: "your video, on the desktop".
    let screen = CGRect(x: 262, y: 372, width: 500, height: 330)
    let screenPath = CGPath(roundedRect: screen, cornerWidth: 44, cornerHeight: 44, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x12063A, 0.45))
    ctx.addPath(screenPath)
    ctx.setFillColor(color(0xFFFFFF, 0.20))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(screenPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([(0, color(0xFFFFFF, 0.10)), (1, color(0xFFFFFF, 0.34))]),
        start: CGPoint(x: screen.midX, y: screen.minY), end: CGPoint(x: screen.midX, y: screen.maxY), options: [])
    ctx.restoreGState()

    ctx.addPath(screenPath)
    ctx.setStrokeColor(color(0xFFFFFF, 0.95))
    ctx.setLineWidth(22)
    ctx.strokePath()

    // Stand.
    ctx.setFillColor(color(0xFFFFFF, 0.95))
    ctx.fill(CGRect(x: 490, y: 318, width: 44, height: 54))
    ctx.addPath(CGPath(
        roundedRect: CGRect(x: 392, y: 296, width: 240, height: 26), cornerWidth: 13, cornerHeight: 13,
        transform: nil))
    ctx.fillPath()

    // Play triangle with rounded joins.
    let play = CGMutablePath()
    play.move(to: CGPoint(x: 470, y: 607))
    play.addLine(to: CGPoint(x: 470, y: 467))
    play.addLine(to: CGPoint(x: 588, y: 537))
    play.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 14, color: color(0x12063A, 0.35))
    // One layer, so the stroke's shadow does not fall on the fill.
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.addPath(play)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.setStrokeColor(color(0xFFFFFF))
    ctx.setLineWidth(26)
    ctx.setLineJoin(.round)
    ctx.drawPath(using: .fillStroke)
    ctx.endTransparencyLayer()
    ctx.restoreGState()
}

func render(width: Int, height: Int, plate: Bool) -> Data {
    let ctx = CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    let scale = max(CGFloat(width), CGFloat(height)) / 1024
    // Centre the square artwork; a wide canvas (saver thumbnail) crops top and bottom.
    ctx.translateBy(x: (CGFloat(width) - 1024 * scale) / 2, y: (CGFloat(height) - 1024 * scale) / 2)
    ctx.scaleBy(x: scale, y: scale)
    draw(in: ctx, plate: plate)
    return NSBitmapImageRep(cgImage: ctx.makeImage()!).representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
var images: [[String: String]] = []
for points in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        let pixels = points * scale
        try render(width: pixels, height: pixels, plate: true).write(to: iconset.appendingPathComponent(name))
        images.append([
            "filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)",
        ])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
    .write(to: iconset.appendingPathComponent("Contents.json"))

// Tile shown for the saver in System Settings.
try render(width: 90, height: 58, plate: false).write(to: savers.appendingPathComponent("thumbnail.png"))
try render(width: 180, height: 116, plate: false).write(to: savers.appendingPathComponent("thumbnail@2x.png"))
print("wrote \(images.count) icons to \(iconset.path)")

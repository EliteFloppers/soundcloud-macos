// Renders the app icon into an .iconset folder: swift Tools/MakeIcon.swift <out.iconset>
import AppKit

func render(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let s = CGFloat(pixels) / 1024
    cg.scaleBy(x: s, y: s)

    // Rounded-square body on the standard macOS grid (824pt body, 100pt margin).
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)

    cg.saveGState()
    cg.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: NSColor.black.withAlphaComponent(0.3).cgColor)
    cg.addPath(shape)
    cg.setFillColor(NSColor(srgbRed: 1, green: 0.33, blue: 0, alpha: 1).cgColor)
    cg.fillPath()
    cg.restoreGState()

    cg.saveGState()
    cg.addPath(shape)
    cg.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(srgbRed: 1.0, green: 0.55, blue: 0.10, alpha: 1).cgColor,
        NSColor(srgbRed: 1.0, green: 0.33, blue: 0.00, alpha: 1).cgColor,
        NSColor(srgbRed: 0.93, green: 0.20, blue: 0.00, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 0.55, 1])!
    cg.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // White cloud with sound bars, centred in the body.
    cg.translateBy(x: -26, y: -40)
    cg.setFillColor(NSColor.white.cgColor)
    let baseY: CGFloat = 400
    let bars: [(x: CGFloat, height: CGFloat)] = [(250, 120), (296, 175), (342, 215), (388, 250)]
    for bar in bars {
        cg.addPath(CGPath(roundedRect: CGRect(x: bar.x, y: baseY, width: 26, height: bar.height),
                          cornerWidth: 13, cornerHeight: 13, transform: nil))
    }
    cg.fillPath()
    cg.addPath(CGPath(roundedRect: CGRect(x: 434, y: baseY, width: 400, height: 150),
                      cornerWidth: 75, cornerHeight: 75, transform: nil))
    cg.addEllipse(in: CGRect(x: 470, y: baseY + 20, width: 290, height: 290))
    cg.addEllipse(in: CGRect(x: 650, y: baseY, width: 200, height: 200))
    cg.fillPath()
    cg.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try render(pixels: size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(pixels: size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}

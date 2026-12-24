import AppKit

// Original 小贴 artwork: a saved page beside a three-point history rail.
// No SF Symbols, external fonts or third-party graphics are used.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let folder = root.appendingPathComponent("build/AppIcon.iconset")
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
func color(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}
func rounded(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ radius: CGFloat, _ fill: NSColor) {
    fill.setFill(); NSBezierPath(roundedRect: NSRect(x: x, y: y, width: w, height: h), xRadius: radius, yRadius: radius).fill()
}
func draw() {
    let background = NSBezierPath(roundedRect: NSRect(x: 64, y: 64, width: 896, height: 896), xRadius: 200, yRadius: 200)
    NSGradient(starting: color(0x153E46), ending: color(0x0B202B))!.draw(in: background, angle: -45)
    rounded(328, 220, 432, 548, 66, color(0x70CFBE))
    rounded(376, 268, 432, 548, 66, color(0xF5F5E9))
    rounded(438, 365, 224, 26, 13, color(0x14545A))
    rounded(438, 431, 298, 24, 12, color(0xC3D4CC))
    rounded(438, 493, 260, 24, 12, color(0xC3D4CC))
    rounded(438, 555, 188, 24, 12, color(0xC3D4CC))
    rounded(228, 309, 16, 378, 8, color(0x378C83))
    for y in [CGFloat(318), 492, 666] {
        color(0x9AE8CA).setFill()
        NSBezierPath(ovalIn: NSRect(x: 208, y: y, width: 56, height: 56)).fill()
    }
    rounded(566, 702, 182, 48, 24, color(0x216D69))
}
func render(_ pixels: Int) throws -> Data {
    let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    let cg = NSGraphicsContext.current!.cgContext
    cg.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    cg.translateBy(x: 0, y: 1024); cg.scaleBy(x: 1, y: -1)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return bitmap.representation(using: .png, properties: [:])!
}
for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: folder.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: folder.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
try render(1024).write(to: root.appendingPathComponent("Assets/AppIcon-preview.png"))

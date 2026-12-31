import AppKit

// Writes the picture files that `iconutil` turns into FreeUse.icns: see `make icon`.
let folder = URL(fileURLWithPath: CommandLine.arguments[1])
for points in [16, 32, 128, 256, 512] {
    // The largest, 1024 pixels, would triple the file and shows only in Finder's biggest preview.
    for scale in [1, 2] where points * scale <= 512 {
        let size = points * scale
        let picture = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: picture)
        Brand.icon(CGFloat(size)).draw(in: NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
        try! picture.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}

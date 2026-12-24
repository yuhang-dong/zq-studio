import AppKit
import Foundation

// The same vector master goes into the Dock, app header and website.
// Leave room around the tile in .icns so it aligns with other macOS icons.
func write(_ source: NSImage, pixels: Int, inset: CGFloat, to file: URL) throws {
    guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels,
                                       bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                       colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
          let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw CocoaError(.fileWriteUnknown) }
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    NSGraphicsContext.current = context
    context.imageInterpolation = .high
    let edge = CGFloat(pixels)
    let bounds = NSRect(x: 0, y: 0, width: edge, height: edge)
    context.cgContext.clear(bounds)
    let margin = (edge * inset).rounded()
    source.draw(in: bounds.insetBy(dx: margin, dy: margin), from: .zero, operation: .sourceOver, fraction: 1)
    guard let png = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
    try png.write(to: file, options: .atomic)
}

guard CommandLine.arguments.count == 3,
      let source = NSImage(contentsOfFile: CommandLine.arguments[1]),
      source.size.width == source.size.height else { throw CocoaError(.fileReadCorruptFile) }
let dir = URL(fileURLWithPath: CommandLine.arguments[2])
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for edge in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let suffix = scale == 1 ? "" : "@2x"
        try write(source, pixels: edge * scale, inset: 0.083,
                  to: dir.appending(path: "icon_\(edge)x\(edge)\(suffix).png"))
    }
}
try write(source, pixels: 256, inset: 0, to: dir.deletingLastPathComponent().appending(path: "ZQMark.png"))

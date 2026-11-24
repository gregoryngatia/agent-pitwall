// Builds the Agent Huddle app icon: the DJ robot (cropped from assets-lab/00-approved/cast-lineup.png
// into scripts/icon-source.png) clipped to the macOS rounded tile, written as an .iconset folder.
// Usage: swift scripts/make-icon.swift <out.iconset> [source.png]   then: iconutil -c icns <out.iconset>
// To change the icon, replace scripts/icon-source.png with any square image.
import AppKit

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let src = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "scripts/icon-source.png"
guard let image = NSImage(contentsOfFile: src), let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    FileHandle.standardError.write(Data("make-icon: cannot read \(src)\n".utf8)); exit(1)
}

func draw(_ ctx: CGContext) {   // 1024 x 1024 space, origin bottom-left; the tile leaves the standard ~100 px margin
    let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
    ctx.saveGState()
    ctx.addPath(CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)); ctx.clip()
    ctx.interpolationQuality = .high
    ctx.draw(cg, in: tile)
    ctx.restoreGState()
}

try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
let sizes: [(String, Int)] = [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128), ("128x128@2x", 256),
                              ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)]
for (name, px) in sizes {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let gc = NSGraphicsContext(bitmapImageRep: rep)!
    gc.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw(gc.cgContext)
    try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
print("wrote \(out)")

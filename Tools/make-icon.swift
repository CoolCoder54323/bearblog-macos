// Renders the app icon into Resources/AppIcon.icns.
//   xcrun swift Tools/make-icon.swift          Bear's text logo ʕ•ᴥ•ʔ (default)
//   xcrun swift Tools/make-icon.swift --svg    the bear head from Resources/icon-source.svg
// The artwork sits on a light rounded square sized like Apple's macOS icon grid
// (824pt tile inside a 1024pt canvas), with a soft drop shadow.
import AppKit

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let svgURL = root.appendingPathComponent("Resources/icon-source.svg")
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
let output = root.appendingPathComponent("Resources/AppIcon.icns")

let useSVG = CommandLine.arguments.contains("--svg")
let logo = useSVG ? NSImage(contentsOf: svgURL) : nil
if useSVG && logo == nil { fatalError("Can't load \(svgURL.path)") }

/// Draws ʕ•ᴥ•ʔ as large as fits `width`, centred on `center`.
func drawKaomoji(width: CGFloat, center: NSPoint) {
    let text = "ʕ•ᴥ•ʔ"
    let color = NSColor(red: 0.17, green: 0.15, blue: 0.13, alpha: 1)
    func attributed(_ size: CGFloat) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold),
            .foregroundColor: color,
        ])
    }
    let probe = attributed(100).size()
    let string = attributed(100 * width / probe.width)
    // Centre on the glyphs' ink, not the line box, so it isn't pushed up by the line height.
    let ink = string.boundingRect(with: .zero, options: [.usesLineFragmentOrigin, .usesDeviceMetrics])
    string.draw(at: NSPoint(x: center.x - ink.midX, y: center.y - ink.midY))
}

func render(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: 1024, height: 1024) // draw in 1024pt units at any pixel size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    let tile = NSRect(x: 100, y: 100, width: 824, height: 824)
    let shape = NSBezierPath(roundedRect: tile, xRadius: 185, yRadius: 185)

    // Shadow under the tile.
    NSGraphicsContext.saveGraphicsState()
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
    shadow.shadowBlurRadius = 28
    shadow.shadowOffset = NSSize(width: 0, height: -12)
    shadow.set()
    NSColor.white.setFill()
    shape.fill()
    NSGraphicsContext.restoreGraphicsState()

    // Warm paper gradient, like a Bear blog page.
    NSGradient(colors: [NSColor(red: 1.0, green: 0.99, blue: 0.97, alpha: 1),
                        NSColor(red: 0.95, green: 0.93, blue: 0.89, alpha: 1)])!
        .draw(in: shape, angle: -90)
    NSColor.black.withAlphaComponent(0.08).setStroke()
    shape.lineWidth = 2
    shape.stroke()

    if let logo {
        // The bear head, centred, a touch above middle.
        let side: CGFloat = 560
        logo.draw(in: NSRect(x: (1024 - side) / 2, y: (1024 - side) / 2 + 10, width: side, height: side))
    } else {
        drawKaomoji(width: 640, center: NSPoint(x: 512, y: 512))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", output.path]
try! task.run()
task.waitUntilExit()
try! render(1024).write(to: root.appendingPathComponent("build/AppIcon-preview.png"))
print(task.terminationStatus == 0 ? "Wrote \(output.path)" : "iconutil failed")

// Draws the EyeLevel app icon and writes Resources/AppIcon.icns.
//   swift scripts/make-icon.swift
// A head on a deep blue squircle with a level line through the eyes and a
// spirit-level bubble below: "keep your head level".
import AppKit

func drawIcon(_ s: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: s, height: s), flipped: false) { _ in
        let ctx = NSGraphicsContext.current!.cgContext
        // macOS icon grid: the body is 824/1024 of the canvas, centred.
        let inset = s * 100 / 1024
        let body = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
        let radius = body.width * 0.2237
        let squircle = CGPath(roundedRect: body, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // Drop shadow under the tile.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03,
                      color: NSColor.black.withAlphaComponent(0.35).cgColor)
        ctx.addPath(squircle)
        ctx.setFillColor(NSColor.black.cgColor)
        ctx.fillPath()
        ctx.restoreGState()

        // Tile: deep blue to teal.
        ctx.saveGState()
        ctx.addPath(squircle)
        ctx.clip()
        let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(red: 0.07, green: 0.16, blue: 0.42, alpha: 1).cgColor,
            NSColor(red: 0.05, green: 0.47, blue: 0.62, alpha: 1).cgColor,
        ] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(bg, start: CGPoint(x: body.minX, y: body.minY),
                               end: CGPoint(x: body.maxX, y: body.maxY), options: [])
        // Soft light from the top.
        let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor,
        ] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: body.midX, y: body.maxY), startRadius: 0,
                               endCenter: CGPoint(x: body.midX, y: body.maxY), endRadius: body.height * 0.75, options: [])

        let cx = body.midX
        let u = body.width / 100   // design units

        // Shoulders.
        let shoulders = CGMutablePath()
        shoulders.move(to: CGPoint(x: cx - 34 * u, y: body.minY))
        shoulders.addCurve(to: CGPoint(x: cx, y: body.minY + 25 * u),
                           control1: CGPoint(x: cx - 33 * u, y: body.minY + 17 * u),
                           control2: CGPoint(x: cx - 20 * u, y: body.minY + 25 * u))
        shoulders.addCurve(to: CGPoint(x: cx + 34 * u, y: body.minY),
                           control1: CGPoint(x: cx + 20 * u, y: body.minY + 25 * u),
                           control2: CGPoint(x: cx + 33 * u, y: body.minY + 17 * u))
        shoulders.closeSubpath()
        ctx.addPath(shoulders)
        ctx.setFillColor(NSColor.white.withAlphaComponent(0.28).cgColor)
        ctx.fillPath()

        // Head.
        let head = CGRect(x: cx - 23 * u, y: body.minY + 30 * u, width: 46 * u, height: 54 * u)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1.2 * u), blur: 3 * u,
                      color: NSColor.black.withAlphaComponent(0.3).cgColor)
        ctx.addEllipse(in: head)
        let headGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
            NSColor(white: 1, alpha: 1).cgColor, NSColor(red: 0.86, green: 0.93, blue: 0.98, alpha: 1).cgColor,
        ] as CFArray, locations: [0, 1])!
        ctx.clip()
        ctx.drawLinearGradient(headGrad, start: CGPoint(x: cx, y: head.maxY), end: CGPoint(x: cx, y: head.minY), options: [])
        ctx.restoreGState()

        // Level line through the eyes, wider than the head.
        let eyeY = head.minY + head.height * 0.56
        ctx.setStrokeColor(NSColor(red: 0.20, green: 0.85, blue: 0.55, alpha: 1).cgColor)
        ctx.setLineWidth(3.2 * u)
        ctx.setLineCap(.round)
        ctx.setLineDash(phase: 0, lengths: [])
        ctx.move(to: CGPoint(x: cx - 34 * u, y: eyeY))
        ctx.addLine(to: CGPoint(x: cx - 26 * u, y: eyeY))
        ctx.move(to: CGPoint(x: cx + 26 * u, y: eyeY))
        ctx.addLine(to: CGPoint(x: cx + 34 * u, y: eyeY))
        ctx.strokePath()

        // Eyes.
        ctx.setFillColor(NSColor(red: 0.07, green: 0.16, blue: 0.42, alpha: 1).cgColor)
        for side: CGFloat in [-1, 1] {
            ctx.fillEllipse(in: CGRect(x: cx + side * 9.5 * u - 3.6 * u, y: eyeY - 3.6 * u, width: 7.2 * u, height: 7.2 * u))
        }
        // Spirit level vial on the chest.
        let vial = CGRect(x: cx - 17 * u, y: body.minY + 7 * u, width: 34 * u, height: 9 * u)
        ctx.addPath(CGPath(roundedRect: vial, cornerWidth: 4.5 * u, cornerHeight: 4.5 * u, transform: nil))
        ctx.setFillColor(NSColor(red: 0.07, green: 0.16, blue: 0.42, alpha: 0.55).cgColor)
        ctx.fillPath()
        ctx.setFillColor(NSColor(red: 0.20, green: 0.85, blue: 0.55, alpha: 1).cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - 6 * u, y: vial.midY - 3 * u, width: 12 * u, height: 6 * u))
        ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(0.8 * u)
        for x in [cx - 7.5 * u, cx + 7.5 * u] {
            ctx.move(to: CGPoint(x: x, y: vial.minY + 1.5 * u))
            ctx.addLine(to: CGPoint(x: x, y: vial.maxY - 1.5 * u))
        }
        ctx.strokePath()
        ctx.restoreGState()
        return true
    }
}

func png(_ image: NSImage, _ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: px, height: px)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    image.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let root = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().deletingLastPathComponent()
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = size * scale
        let name = scale == 1 ? "icon_\(size)x\(size).png" : "icon_\(size)x\(size)@2x.png"
        try png(drawIcon(CGFloat(px)), px).write(to: iconset.appendingPathComponent(name))
    }
}
try png(drawIcon(1024), 1024).write(to: FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-preview.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "wrote Resources/AppIcon.icns" : "iconutil failed")

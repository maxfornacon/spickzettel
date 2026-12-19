// Renders Resources/AppIcon.icns: run `swift Scripts/make-icon.swift`
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: out)
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let inset = s * 0.09
    let rect = NSRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.19, yRadius: s * 0.19)
    NSGradient(colors: [NSColor(red: 0.16, green: 0.18, blue: 0.30, alpha: 1),
                        NSColor(red: 0.06, green: 0.07, blue: 0.12, alpha: 1)])!.draw(in: path, angle: -90)
    // two key halves
    let keyW = rect.width * 0.105, gapX = rect.width * 0.03
    for side in 0..<2 {
        for row in 0..<3 {
            for col in 0..<3 {
                let stagger: [CGFloat] = [0.0, -0.035, 0.02]
                let x0 = side == 0 ? rect.minX + rect.width * 0.12 : rect.maxX - rect.width * 0.12 - 3 * keyW - 2 * gapX
                let c = side == 0 ? col : 2 - col
                let x = x0 + CGFloat(col) * (keyW + gapX)
                let y = rect.minY + rect.height * 0.42 + CGFloat(2 - row) * (keyW + gapX) + stagger[c] * rect.height
                let k = NSBezierPath(roundedRect: NSRect(x: x, y: y, width: keyW, height: keyW), xRadius: keyW * 0.2, yRadius: keyW * 0.2)
                let hot = side == 1 && row == 1 && col == 1
                (hot ? NSColor(red: 0.25, green: 0.55, blue: 1, alpha: 1) : NSColor(white: 1, alpha: 0.22)).setFill()
                k.fill()
            }
        }
    }
    let para = NSMutableParagraphStyle()
    para.alignment = .center
    let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: s * 0.2, weight: .heavy),
        .foregroundColor: NSColor(red: 1, green: 0.62, blue: 0.2, alpha: 1),
        .paragraphStyle: para,
    ]
    ("{ ( [" as NSString).draw(in: NSRect(x: rect.minX, y: rect.minY + rect.height * 0.08, width: rect.width, height: s * 0.28), withAttributes: attrs)
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for size in [16, 32, 128, 256, 512] {
    try render(size).write(to: out.appendingPathComponent("icon_\(size)x\(size).png"))
    try render(size * 2).write(to: out.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
print("ok")

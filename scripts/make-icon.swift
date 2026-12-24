// Draws the WG-multi app icon and writes Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift OUT.icns
// "WG" over "Multi", hand-drawn strokes on a red rounded square.
import AppKit

let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write("usage: make-icon.swift OUT.icns\n".data(using: .utf8)!)
    exit(2)
}
let out = URL(fileURLWithPath: args[1])

func draw(size px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024

    // Rounded square on the standard macOS grid: 824 pt body inside a 1024 canvas.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let shape = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    NSGradient(starting: NSColor(srgbRed: 0.72, green: 0.16, blue: 0.18, alpha: 1),
               ending: NSColor(srgbRed: 0.40, green: 0.06, blue: 0.09, alpha: 1))!
        .draw(in: shape, angle: -90)

    // Lettering drawn as stroked paths (no font, so no font licence applies).
    func stroke(_ width: CGFloat, _ color: NSColor, _ build: (NSBezierPath) -> Void) {
        let path = NSBezierPath()
        path.lineWidth = width * s
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        build(path)
        color.setStroke()
        path.stroke()
    }
    func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * s, y: y * s) }

    // "WG"
    stroke(62, .white) { w in
        w.move(to: p(222, 745)); w.line(to: p(284, 535)); w.line(to: p(342, 695))
        w.line(to: p(400, 535)); w.line(to: p(462, 745))
    }
    stroke(62, .white) { g in
        g.appendArc(withCenter: p(683, 640), radius: 105 * s, startAngle: 40, endAngle: 0, clockwise: false)
        g.line(to: p(700, 640))
    }

    // "Multi"
    let soft = NSColor(srgbRed: 0.97, green: 0.90, blue: 0.90, alpha: 1)
    stroke(34, soft) { m in
        m.move(to: p(300, 245)); m.line(to: p(300, 375)); m.line(to: p(360, 290))
        m.line(to: p(420, 375)); m.line(to: p(420, 245))
    }
    stroke(34, soft) { u in
        u.move(to: p(465, 340)); u.line(to: p(465, 285))
        u.appendArc(withCenter: p(505, 285), radius: 40 * s, startAngle: 180, endAngle: 0, clockwise: false)
        u.line(to: p(545, 340)); u.move(to: p(545, 285)); u.line(to: p(545, 245))
    }
    stroke(34, soft) { l in l.move(to: p(592, 385)); l.line(to: p(592, 245)) }
    stroke(34, soft) { t in
        t.move(to: p(655, 375)); t.line(to: p(655, 245))
        t.move(to: p(630, 340)); t.line(to: p(685, 340))
    }
    stroke(34, soft) { i in i.move(to: p(735, 340)); i.line(to: p(735, 245)) }
    soft.setFill()
    NSBezierPath(ovalIn: NSRect(x: 715 * s, y: 367 * s, width: 40 * s, height: 40 * s)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let fm = FileManager.default
let set = fm.temporaryDirectory.appendingPathComponent("wgm-\(UUID().uuidString).iconset")
try fm.createDirectory(at: set, withIntermediateDirectories: false)
defer { try? fm.removeItem(at: set) }
for base in [16, 32, 128, 256, 512] {
    try draw(size: base).write(to: set.appendingPathComponent("icon_\(base)x\(base).png"))
    try draw(size: base * 2).write(to: set.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", out.path]
try p.run()
p.waitUntilExit()
exit(p.terminationStatus)

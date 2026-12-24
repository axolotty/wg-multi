// Draws the WG-multi app icon and writes Resources/AppIcon.icns.
// Usage: swift scripts/make-icon.swift OUT.icns
// The motif is original: three parallel tunnels, each with a moving dot.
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
    NSGradient(starting: NSColor(srgbRed: 0.10, green: 0.42, blue: 0.62, alpha: 1),
               ending: NSColor(srgbRed: 0.05, green: 0.17, blue: 0.33, alpha: 1))!
        .draw(in: shape, angle: -90)

    // Three tunnels: light capsules with a bright dot at different positions.
    let dots: [CGFloat] = [0.70, 0.30, 0.55]
    for (i, t) in dots.enumerated() {
        let y = (702 - CGFloat(i) * 190) * s
        let lane = NSRect(x: 230 * s, y: y - 45 * s, width: 564 * s, height: 90 * s)
        NSColor(white: 1, alpha: 0.22).setFill()
        NSBezierPath(roundedRect: lane, xRadius: 45 * s, yRadius: 45 * s).fill()
        let cx = lane.minX + 45 * s + t * (lane.width - 90 * s)
        NSColor(srgbRed: 0.55, green: 0.95, blue: 0.85, alpha: 1).setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - 34 * s, y: y - 34 * s, width: 68 * s, height: 68 * s)).fill()
    }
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

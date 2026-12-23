// Draws App/AppIcon.icns: swift scripts/make-icon.swift
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)
    // Apple's macOS grid: an 824 pt tile centred on a 1024 pt canvas.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: NSColor(srgbRed: 0.02, green: 0.42, blue: 0.62, alpha: 1),
               ending: NSColor(srgbRed: 0.16, green: 0.73, blue: 0.80, alpha: 1))!.draw(in: tile, angle: 90)
    NSColor.white.setFill()
    func bar(_ x: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        NSBezierPath(roundedRect: NSRect(x: x - width / 2, y: 512 - height / 2, width: width, height: height),
                     xRadius: min(width, height) / 2, yRadius: min(width, height) / 2).fill()
    }
    // A waveform whose centre is a medical cross.
    bar(512, 84, 420); bar(512, 260, 84)
    for (offset, height) in [(200.0, 250.0), (290.0, 130.0)] { bar(512 - offset, 56, height); bar(512 + offset, 56, height) }
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(filePath: NSTemporaryDirectory()).appending(path: "AppIcon.iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appending(path: "icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appending(path: "icon_\(size)x\(size)@2x.png"))
}
let iconutil = try Process.run(URL(filePath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", "App/AppIcon.icns"])
iconutil.waitUntilExit()

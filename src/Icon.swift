import AppKit

let source = URL(fileURLWithPath: "assets/haven-logo-v2.png")
guard let mark = NSImage(contentsOf: source) else { fatalError("Cannot load Haven logo") }
let dir = URL(fileURLWithPath: "target/Haven.iconset")
try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = CGFloat(size * scale)
        let image = NSImage(size: NSSize(width: pixels, height: pixels))
        image.lockFocus()
        mark.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels),
                  from: NSRect(origin: .zero, size: mark.size), operation: .copy, fraction: 1)
        image.unlockFocus()
        let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: dir.appendingPathComponent(name))
    }
}

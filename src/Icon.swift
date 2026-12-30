import AppKit
let dir = URL(fileURLWithPath:"target/Haven.iconset")
try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n = CGFloat(size * scale)
        let icon = NSImage(size:NSSize(width:n,height:n))
        icon.lockFocus()
        let box = NSRect(x:n*0.08,y:n*0.08,width:n*0.84,height:n*0.84)
        let path = NSBezierPath(roundedRect:box,xRadius:n*0.19,yRadius:n*0.19)
        NSGradient(starting:NSColor.systemBlue,ending:NSColor.systemIndigo)!.draw(in:path,angle:-75)
        let boat = NSImage(systemSymbolName:"sailboat.fill",accessibilityDescription:nil)!
            .withSymbolConfiguration(.init(paletteColors:[.white]))!
        boat.draw(in:box.insetBy(dx:n*0.13,dy:n*0.13))
        icon.unlockFocus()
        let bitmap = NSBitmapImageRep(data:icon.tiffRepresentation!)!
        let name = "icon_\(size)x\(size)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:dir.appendingPathComponent(name))
    }
}

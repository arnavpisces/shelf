import AppKit

let dir = ".build/Shelf.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
for points in [16,32,128,256,512] {
    for scale in [1,2] {
        let width = points * scale
        let bitmap = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:width,pixelsHigh:width,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        let ctx = NSGraphicsContext(bitmapImageRep:bitmap)!
        NSGraphicsContext.current = ctx
        ctx.cgContext.scaleBy(x:CGFloat(width)/1024,y:CGFloat(width)/1024)
        let tile = NSBezierPath(roundedRect:NSRect(x:92,y:92,width:840,height:840),xRadius:196,yRadius:196)
        NSGradient(starting:NSColor(white:0.21,alpha:1),ending:NSColor(white:0.045,alpha:1))!.draw(in:tile,angle:-90)
        let shape = NSBezierPath()
        shape.move(to:NSPoint(x:379,y:289))
        shape.line(to:NSPoint(x:379,y:735))
        shape.line(to:NSPoint(x:743,y:512))
        shape.close()
        shape.lineJoinStyle = .round; shape.lineWidth = 78
        NSColor(srgbRed:1,green:0.68,blue:0.24,alpha:1).set()
        shape.stroke(); shape.fill()
        NSGradient(starting:NSColor(srgbRed:1,green:0.87,blue:0.53,alpha:1),ending:NSColor(srgbRed:1,green:0.58,blue:0.2,alpha:1))!.draw(in:shape,angle:-55)
        ctx.flushGraphics()
        let name = "icon_\(points)x\(points)" + (scale == 2 ? "@2x" : "") + ".png"
        try bitmap.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir+"/"+name))
    }
}

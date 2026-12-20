import AppKit
import CoreText
let file=URL(fileURLWithPath:"app/src/main/res/font/instrument.ttf")
CTFontManagerRegisterFontsForURL(file as CFURL,.process,nil)
let buffer=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:320,pixelsHigh:180,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:buffer)
NSGradient(starting:NSColor(calibratedWhite:0.06,alpha:1),ending:NSColor(red:0.33,green:0.16,blue:0.08,alpha:1))!.draw(in:NSMakeRect(0,0,320,180),angle:320)
NSColor(red:1,green:0.72,blue:0.38,alpha:1).setFill()
for (i,w) in [CGFloat(26),38,50].enumerated() {
    let r=NSMakeRect(76-w/2,[112,106,65][i],w,i==2 ? 37 : 3)
    NSBezierPath(roundedRect:r,xRadius:6,yRadius:6).fill()
}
let play=NSBezierPath()
play.move(to:NSMakePoint(71,73));play.line(to:NSMakePoint(87,83));play.line(to:NSMakePoint(71,94));play.close()
NSColor.black.setFill();play.fill()
("Shelf" as NSString).draw(at:NSMakePoint(118,42),withAttributes:[.font:NSFont(name:"InstrumentSerif-Regular",size:78)!, .foregroundColor:NSColor.white])
try buffer.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:"app/src/main/res/drawable/banner.png"))

import AppKit
import Foundation
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("FlashSnip/Assets.xcassets")
func icon(_ n:Int, _ file:URL) {
    let image = NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep:image)
    let ctx=NSGraphicsContext.current!.cgContext
    let s = CGFloat(n)/1024
    ctx.scaleBy(x:s,y:s)
    func color(_ hex: Int,_ a:CGFloat=1)-> NSColor { .init(srgbRed:CGFloat((hex>>16)&255)/255,green:CGFloat((hex>>8)&255)/255,blue:CGFloat(hex&255)/255,alpha:a) }
    let r=CGRect(x:84,y:86,width:856,height:856)
    let tile=NSBezierPath(roundedRect:r,xRadius:198,yRadius:198)
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-14*s),blur:25*s,color:color(0x0c3577,0.32).cgColor)
    color(0x2257cb).setFill();tile.fill()
    ctx.restoreGState()
    NSGradient(colors:[color(0x29c9ef),color(0x3465ee),color(0x362098)])!.draw(in:tile,angle:310)
    tile.lineWidth=4;color(0xffffff,0.28).setStroke();tile.stroke()
    ctx.saveGState()
    ctx.setShadow(offset:CGSize(width:0,height:-12*s),blur:14*s,color:color(0x083785,0.26).cgColor)
    // Two independent layers, offset like a selection pinned over the source.
    ctx.translateBy(x:512,y:512)
    ctx.rotate(by:CGFloat.pi/13)
    let back = NSBezierPath(roundedRect:CGRect(x:-269,y:-169,width:463,height:390),xRadius:85,yRadius:85)
    NSGradient(colors:[color(0x6deaff),color(0xc6faff)])!.draw(in:back,angle:60)
    ctx.rotate(by:-CGFloat.pi/13)
    let card = NSBezierPath(roundedRect:CGRect(x:-176,y:-225,width:473,height:377),xRadius:84,yRadius:84)
    NSGradient(colors:[color(0xdfeaff),color(0xffffff)])!.draw(in:card,angle:65)
    ctx.setShadow(offset:.zero,blur:0,color:nil)
    let corner=NSBezierPath()
    corner.lineWidth=30;corner.lineCapStyle = .round
    ctx.translateBy(x:60,y:-36)
    for _ in 0..<2 {
        corner.removeAllPoints()
        corner.move(to:CGPoint(x:-160,y:23))
        corner.line(to:CGPoint(x:-160,y:73))
        corner.curve(to:CGPoint(x:-120,y:113),controlPoint1:CGPoint(x:-160,y:98),controlPoint2:CGPoint(x:-145,y:113))
        corner.line(to:CGPoint(x:-66,y:113))
        color(0x365bea).setStroke();corner.stroke()
        ctx.rotate(by:CGFloat.pi)
    }
    let bolt=NSBezierPath()
    bolt.move(to:.init(x:42,y:127))
    for (x,y) in [(-91,-14),(-15,-14),(-44,-128),(94,19),(15,19)]{
        bolt.line(to:.init(x:x,y:y))
    }
    bolt.close()
    bolt.lineJoinStyle = .round
    bolt.lineWidth=10
    color(0x3156de).setStroke();bolt.stroke()
    NSGradient(colors:[color(0x3079ff),color(0x3925b4)])!.draw(in:bolt,angle:260)
    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    try! image.representation(using:.png,properties:[:])!.write(to:file)
}
for n in [16,32,128,256,512] {for scale in 1...2 {
    let suffix = scale == 2 ? "@2x" : ""
    icon(n*scale,root.appendingPathComponent("AppIcon.appiconset/icon_\(n)x\(n)\(suffix).png"))
}}

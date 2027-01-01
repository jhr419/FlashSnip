import Foundation
import AppKit

// Draw the Finder background in points. Finder itself supplies both app
// icons, the draggable folder alias, documentation folder and filenames.
let W=672,H=470
func color(_ value:Int,_ opacity:CGFloat=1)->NSColor{
    NSColor(srgbRed:CGFloat((value>>16)&255)/255,green:CGFloat((value>>8)&255)/255,blue:CGFloat(value&255)/255,alpha:opacity)
}
func make(_ factor:Int,_ output:URL)throws{
    let w=W*factor,h=H*factor
    guard let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:w,pixelsHigh:h,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0),
          let c=NSGraphicsContext(bitmapImageRep:rep) else{throw CocoaError(.fileWriteUnknown)}
    NSGraphicsContext.saveGraphicsState()
    defer{NSGraphicsContext.restoreGraphicsState()}
    NSGraphicsContext.current=c
    let g=c.cgContext
    g.scaleBy(x:CGFloat(factor),y:CGFloat(factor))
    func rect(_ x:CGFloat,_ y:CGFloat,_ width:CGFloat,_ height:CGFloat)->CGRect{.init(x:x,y:CGFloat(H)-y-height,width:width,height:height)}
    func label(_ text:String,_ x:CGFloat,_ top:CGFloat,_ size:CGFloat,_ weight:NSFont.Weight,_ col:Int,align:CGFloat=0){
        let a:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size,weight:weight),.foregroundColor:color(col)]
        let s=text as NSString,d=s.size(withAttributes:a)
        s.draw(at:.init(x:x-align*d.width,y:CGFloat(H)-top-d.height),withAttributes:a)
    }
    let page=rect(0,0,672,470)
    color(0xf6f8fc).setFill();page.fill()
    label("FlashSnip",36,25,25,.bold,0x182642)
    
    label("1.1.1    /    Apple Silicon",636,37,13,.medium,0x536882,align:1)
    let area=NSBezierPath(roundedRect:rect(32,84,608,206),xRadius:20,yRadius:20)
    NSGradient(starting:color(0xe5f1ff),ending:color(0xf0f5ff))!.draw(in:area,angle:-28)
    color(0xc4d8f5).setStroke();area.lineWidth=1;area.stroke()
    label("将 FlashSnip 拖到「应用程序」",336,106,18,.semibold,0x17305b,align:0.5)
    let path=NSBezierPath()
    path.move(to:.init(x:288,y:274));path.line(to:.init(x:382,y:274))
    path.move(to:.init(x:368,y:288));path.line(to:.init(x:382,y:274));path.line(to:.init(x:368,y:260))
    path.lineWidth=4.5;path.lineCapStyle = .round;path.lineJoinStyle = .round
    color(0x2875ec).setStroke();path.stroke()
    label("首次使用",237,329,18,.semibold,0x1f304c)
    label("打开左侧文件夹，可查阅使用指南和功能对照。",237,364,14,.regular,0x485c75)
    label("第一次截取屏幕时，请按 macOS 提示授权。",237,390,14,.regular,0x485c75)
    rep.size=NSSize(width:W,height:H)
    try rep.representation(using:.png,properties:[:])!.write(to:output)
}
let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
try make(1,folder.appendingPathComponent("install.png"))
try make(2,folder.appendingPathComponent("install@2x.png"))

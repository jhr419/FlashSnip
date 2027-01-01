import AppKit
extension PinWindowController {
    func pulse(){
        let animation=CAKeyframeAnimation()
        animation.keyPath="frameOrigin";animation.duration=0.32
        let point=panel.frame.origin
        animation.values=[0,-6,5,-4,2,0].map{NSValue(point:.init(x:point.x+CGFloat($0),y:point.y))}
        panel.animations=["frameOrigin":animation]
        panel.animator().setFrameOrigin(point)
    }
    func refreshPass(){
        canvas.updateHUD()
        panel.ignoresMouseEvents=passThrough
        panel.alphaValue=passOpacity
        #if DEBUG
        if ProcessInfo.processInfo.environment["PINLOOM_QA_PATH"] != nil {panel.alphaValue=0}
        #endif
    }
    var passOpacity:CGFloat{
        let cap=max(0.1,min(1,UserDefaults.standard.object(forKey:"pinPassOpacity") as? Double ?? 0.5))
        return passThrough ? min(cap,record.alpha):record.alpha
    }
}

extension PinCanvas{
    private static let tile = Loom.bitmap(CGSize(width: 20, height: 20)) { rect in
        NSColor(white: 0.93, alpha: 1).setFill()
        rect.fill()
        NSColor(white: 0.81, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: 10, height: 10).fill()
        CGRect(x: 10, y: 10, width: 10, height: 10).fill()
    }
    func chessboard() {
        guard let image = Self.tile?.loomCG, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.clip(to: bounds)
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: 20, height: 20), byTiling: true)
        context.restoreGState()
    }
    func drawTitle(_ name:String){
        let style=NSMutableParagraphStyle();style.lineBreakMode = .byTruncatingTail
        let text=NSAttributedString(string:name,attributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.white,.paragraphStyle:style])
        let size=text.size()
        let w=min(bounds.width-8,size.width+20),h:CGFloat=22
        guard w>22,h<bounds.height else{return}
        let box=CGRect(x:bounds.midX-w/2,y:UserDefaults.standard.bool(forKey:"pinTitleTop") ? bounds.maxY-h-5:5,width:w,height:h)
        NSColor.black.withAlphaComponent(0.65).setFill()
        NSBezierPath(roundedRect:box,xRadius:9,yRadius:9).fill()
        text.draw(in:box.insetBy(dx:10,dy:3))
    }
}

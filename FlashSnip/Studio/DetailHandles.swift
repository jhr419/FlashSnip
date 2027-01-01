import AppKit
import Carbon

final class DetailDrag {
    enum Part {case start,sweep,hole,anchor,caption}
    let part:Part
    let target:Annotation
    let snapshot:Annotation
    let initial:CGPoint
    init(_ part:Part,_ target:Annotation,_ p:CGPoint){
        self.part=part;self.target=target;self.snapshot=target.clone()
        initial=target.rotatedPoint(p,undo:true)
    }

    func update(_ p:CGPoint,snap:Bool) {
        let current=target.rotatedPoint(p,undo:true)
        let delta=CGPoint(x:current.x-initial.x,y:current.y-initial.y)
        guard hypot(delta.x,delta.y)>0.3 else{target.details=snapshot.details;return}
        var style=snapshot.layerStyle
        let r=target.boundingRect
        let x=(current.x-r.midX)/max(1,r.width/2),y=(current.y-r.midY)/max(1,r.height/2)
        var angle=atan2(y,x)*180 / .pi
        if angle<0 {angle+=360}
        if snap {angle=(angle/15).rounded()*15}
        switch part {
        case .start:style.start=angle
        case .sweep:
            let a=(angle-style.start+360).truncatingRemainder(dividingBy:360)
            style.sweep = a<1 || a>358 ? 360:max(1,a)
        case .hole:
            let d=hypot(x,y)
            style.hole = min(0.94,d<0.05 ? 0:(snap ? (10*d).rounded()/10:d))
        case .anchor:
            let c=target.shapeCenter
            var v=CGPoint(x:current.x-c.x,y:current.y-c.y)
            if snap{
                let a=(atan2(v.y,v.x)*4 / .pi).rounded() * .pi/4,d=hypot(v.x,v.y)
                v = .init(x:cos(a)*d,y:sin(a)*d)
            }
            style.pointer=v
        case .caption:
            if !snap || abs(delta.x)>abs(delta.y){style.offset.x+=delta.x}
            if !snap || abs(delta.x)<=abs(delta.y){style.offset.y+=delta.y}
        }
        if style.valid {target.details=style}
    }
}

extension OverlayView {
    private func handles(_ a:Annotation) -> [(DetailDrag.Part,CGPoint,NSColor)] {
        if a.tool == .text,let p=a.textPointerEnd{return [(.anchor,a.rotatedPoint(p),.systemOrange)]}
        let b=a.boundingRect
        guard a.tool == .ellipse,min(b.width,b.height)>25 else{return []}
        let d=a.layerStyle
        let start=a.rotatedPoint(d.radialPoint(in:b,angle:d.start))
        let end=a.rotatedPoint(d.radialPoint(in:b,angle:d.start+d.sweep,factor:d.sweep>330 || d.sweep<30 ? 0.73:1))
        let center=a.rotatedPoint(d.radialPoint(in:b,angle:d.start+d.sweep/2,factor:d.hole))
        return [(.start,start,.systemBlue),(.sweep,end,.systemOrange),(.hole,center,.systemTeal)]
    }
    private var canUseDetails:Bool{
        state == .selected && !isRecording && !isRecognizingText && !isScrollCapturing && !markInput.active &&
        textEditView==nil && !UserDefaults.standard.bool(forKey:"loomNoReedit") && currentTool != .colorSampler && currentTool != .crop
    }
    func drawDetailHandles(){
        guard canUseDetails,let a=detailLayer,annotations.contains(where:{$0===a}) else{return}
        NSGraphicsContext.saveGraphicsState()
        defer{NSGraphicsContext.restoreGraphicsState()}
        for (kind,p,c) in handles(a) {
            let center=canvasToView(p),size:CGFloat = detailDrag?.part==kind ? 13:10
            let path=NSBezierPath(ovalIn:.init(x:center.x-size/2,y:center.y-size/2,width:size,height:size))
            NSColor.black.withAlphaComponent(0.45).setStroke();path.lineWidth=4;path.stroke()
            c.setFill();path.fill();NSColor.white.setStroke();path.lineWidth=1.6;path.stroke()
        }
        if let drag=detailDrag,drag.target.tool == .ellipse{
            let style=drag.target.layerStyle
            let caption="起点 \(Int(style.start.rounded()))°    角度 \(Int(style.sweep.rounded()))°    内径 \(Int((style.hole*100).rounded()))%" as NSString
            let attrs:[NSAttributedString.Key:Any]=[.font:NSFont.monospacedDigitSystemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.white]
            let s=caption.size(withAttributes:attrs)
            let p=canvasToView(.init(x:a.boundingRect.midX,y:a.boundingRect.maxY))
            let b=CGRect(x:min(visibleRect.maxX-s.width-20,max(visibleRect.minX+4,p.x-s.width/2-8)),y:min(visibleRect.maxY-30,max(visibleRect.minY+4,p.y+14)),width:s.width+16,height:s.height+9)
            NSColor(white:0.08,alpha:0.91).setFill();NSBezierPath(roundedRect:b,xRadius:6,yRadius:6).fill()
            caption.draw(at:.init(x:b.minX+8,y:b.minY+5),withAttributes:attrs)
        }
    }
    func editLayer(_ layer:Annotation,style:AnnotationDetails?,fill:RectFillStyle?=nil,number:Int?=nil){
        guard annotations.contains(where:{$0===layer}), style?.valid != false else{return}
        let snapshot=layer.clone()
        if let fill,layer.tool == .ellipse{layer.rectFillStyle=fill}
        if let number,layer.tool == .number {layer.number=layer.numberFormat.bounded(number)}
        layer.details=style
        if snapshot.details != layer.details || snapshot.rectFillStyle != layer.rectFillStyle || snapshot.number != layer.number {
            pushPropertyChangeUndo(annotation:layer,snapshot:snapshot)
        }
        selectAnnotations([layer])
        cachedCompositedImage=nil;needsDisplay=true
    }
    func detailMouseDown(_ event:NSEvent) -> Bool {
        guard canUseDetails,!event.modifierFlags.contains(.option), !event.modifierFlags.contains(.command) else{return false}
        let point=convert(event.locationInWindow,from:nil)
        let p=viewToCanvas(point)
        let hit=annotations.reversed().first(where:{$0.hitTest(point:p)})
        if event.clickCount==1 {detailHitBeforeFirstClick=hit}
        if event.clickCount>=2,
           let a=hit,a===detailHitBeforeFirstClick,a.tool.detailTitle != nil,
           a.tool != .text,a.linkStyle==nil {
            selectAnnotations([a]);openLayerOptions(a,at:point);return true
        }
        guard let a=detailLayer,annotations.contains(where:{$0===a}) else{return false}
        let nearest=handles(a).compactMap{(kind,x,_) -> (DetailDrag.Part,CGFloat)? in
            let pos=canvasToView(x),distance=hypot(pos.x-point.x,pos.y-point.y)
            return distance<=7 ? (kind,distance):nil
        }.min{$0.1<$1.1}
        if let hit=nearest {
            detailDrag=DetailDrag(hit.0,a,p);needsDisplay=true;return true
        }
        if a.noteLayout()?.contains(a.rotatedPoint(p,undo:true))==true{
            detailDrag=DetailDrag(.caption,a,p);NSCursor.closedHand.set();return true
        }
        return false
    }
    func detailMoved(_ event:NSEvent,finish:Bool) -> Bool {
        guard let drag=detailDrag else{return false}
        guard annotations.contains(where:{$0===drag.target}) else{detailDrag=nil;return false}
        drag.update(viewToCanvas(convert(event.locationInWindow,from:nil)),snap:event.modifierFlags.contains(.shift))
        if finish {
            if drag.target.details != drag.snapshot.details{pushPropertyChangeUndo(annotation:drag.target,snapshot:drag.snapshot)}
            detailDrag=nil;NSCursor.arrow.set()
        }
        cachedCompositedImage=nil;needsDisplay=true
        return true
    }
    func detailKeys(_ event:NSEvent) -> Bool {
        let code=Int(event.keyCode)
        if let drag=detailDrag,code==kVK_Escape {
            drag.target.details=drag.snapshot.details;detailDrag=nil
            cachedCompositedImage=nil;needsDisplay=true;NSCursor.arrow.set();return true
        }
        let mods=event.modifierFlags.intersection([.command,.option,.control,.shift])
        if mods.isEmpty,state == .selected,currentTool == .number,textEditView==nil,!markInput.active,!isRecording,!isScrollCapturing,
           code==kVK_ANSI_Z || code==kVK_ANSI_X {
            setNextNumber(nextNumberValue + (code==kVK_ANSI_Z ? 1:-1))
            return true
        }
        guard canUseDetails,let a=detailLayer,a.tool.detailTitle != nil,a.linkStyle==nil else{return false}
        if (code==kVK_ANSI_A && mods.isEmpty && a.tool == .number) || (mods == .option && code==kVK_Return){
            openLayerOptions(a);return true
        }
        return false
    }
}

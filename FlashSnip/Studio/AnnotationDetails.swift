import AppKit

/// Stored with the layer. Offsets are local to the shape so moving or
/// duplicating it keeps captions and leader arrows attached.
struct AnnotationDetails: Codable, Equatable {
    enum Badge: String, Codable, CaseIterable {
        case disc="实心圆", outlined="描边圆", ring="空心圆", plain="仅文字", square="圆角方块"
    }
    enum Connector: String, Codable, CaseIterable {
        case straight="单线", tangent="双线", dashed="虚线", hidden="无连线"
    }
    enum Backing: String, Codable, CaseIterable {
        case tinted="同色底", white="白色底", clear="透明", custom="自定义"
    }
    var start: CGFloat = 33
    var sweep: CGFloat = 360
    var hole: CGFloat = 0
    var note = ""
    var fontName = ""
    var size: CGFloat = 0
    var bold = true
    var italic = false
    var follow = false
    var leader = true
    var offset = CGPoint.zero
    var badge = Badge.disc
    var backing = Backing.white
    var foreground = "#FFFFFF"
    var background = "#2259A8"
    var badgeInk = ""
    var badgeScale:CGFloat?
    var pointerScale:CGFloat?
    var customBadge:Bool {badge != .disc || !badgeInk.isEmpty || badgeScale != nil || pointerScale != nil}
    var pointer: CGPoint?
    var connector = Connector.straight
    var squareLens = false

    var valid: Bool {
        func validPoint(_ p:CGPoint)->Bool{p.x.isFinite && p.y.isFinite && max(abs(p.x),abs(p.y))<2_000_000}
        return start.isFinite && (0...360).contains(start) && sweep.isFinite && (1...360).contains(sweep)
          && hole.isFinite && (0...0.94).contains(hole) && note.utf8.count<=8192 && fontName.utf8.count<=512
          && size.isFinite && (0...120).contains(size) && validPoint(offset) && (pointer.map(validPoint) ?? true)
          && (0.5...1.45).contains(badgeScale ?? 1) && (0.5...2.5).contains(pointerScale ?? 1)
          && [foreground,background,badgeInk].allSatisfy{$0.utf8.count<32}
    }
    var isArc: Bool {sweep<360 || hole>0}
    func radialPoint(in rect:CGRect,angle:CGFloat,factor:CGFloat=1)->CGPoint {
        let t=angle * .pi/180
        return .init(x:rect.midX+factor*rect.width*cos(t)/2,y:rect.midY+factor*rect.height*sin(t)/2)
    }
    func sectorPath(in rect:CGRect)->CGPath {
        let p=CGMutablePath()
        guard valid,rect.width>0,rect.height>0 else{return p}
        if sweep==360 {
            p.addEllipse(in:rect)
            if hole>0 {p.addEllipse(in:rect.insetBy(dx:rect.width*(1-hole)/2,dy:rect.height*(1-hole)/2))}
            return p
        }
        let t=CGAffineTransform(translationX:rect.midX,y:rect.midY).scaledBy(x:rect.width/2,y:rect.height/2)
        let a=start * .pi/180,b=(start+sweep) * .pi/180
        p.addArc(center:.zero,radius:1,startAngle:a,endAngle:b,clockwise:false,transform:t)
        if hole>0 { p.addArc(center:.zero,radius:hole,startAngle:b,endAngle:a,clockwise:true,transform:t) }
        else { p.addLine(to:CGPoint(x:rect.midX,y:rect.midY)) }
        p.closeSubpath()
        return p
    }
}

extension AnnotationTool {
    var detailTitle: String? {
        switch self {
        case .ellipse: return "扇形与圆环"
        case .arrow,.line: return "说明文字"
        case .number: return "序号外观与说明"
        case .text: return "文字指向箭头"
        case .loupe: return "放大镜外观"
        default: return nil
        }
    }
}

extension Annotation {
    var layerStyle: AnnotationDetails { details ?? AnnotationDetails() }
    var shapeCenter: CGPoint { CGPoint(x:boundingRect.midX,y:boundingRect.midY) }
    func rotatedPoint(_ p:CGPoint,undo:Bool=false) -> CGPoint {
        guard rotation != 0, supportsRotation else{return p}
        let angle = undo ? -rotation:rotation,c=shapeCenter
        let x=p.x-c.x,y=p.y-c.y
        return .init(x:c.x+cos(angle)*x-sin(angle)*y,y:c.y+sin(angle)*x+cos(angle)*y)
    }
    func hitSector(_ p:CGPoint,_ margin:CGFloat) -> Bool {
        let path=layerStyle.sectorPath(in:boundingRect)
        if rectFillStyle != .stroke && path.contains(p,using:.evenOdd){return true}
        return path.copy(strokingWithWidth:max(strokeWidth,margin*2,1),lineCap:.round,lineJoin:.round,miterLimit:10).contains(p)
    }
    func drawSector(_ style: AnnotationDetails) {
        let rect=boundingRect
        let path=NSBezierPath(cgPath:style.sectorPath(in:rect))
        path.windingRule = .evenOdd
        path.lineJoinStyle = .round
        let baseWidth = rectFillStyle == .fill ? 0:strokeWidth
        if let outlineColor {
            path.lineWidth=baseWidth+6
            outlineColor.setStroke()
            path.stroke()
        }
        if rectFillStyle != .stroke {
            color.withAlphaComponent(color.alphaComponent*(rectFillStyle == .fill ? 1:0.5)).setFill()
            path.fill()
        }
        if rectFillStyle != .fill {
            path.lineWidth=strokeWidth
            if lineStyle != .solid && outlineColor==nil {
                let radius=(rect.width+rect.height)/4
                let arcs=CGFloat.pi*2*radius*(1+style.hole)*style.sweep/360
                lineStyle.applyFitted(to:path,pathLength:arcs+(style.sweep==360 ? 0:2*radius*(1-style.hole)))
            }
            color.setStroke();path.stroke()
        }
    }

    private var captionBase: (CGPoint,CGFloat) {
        if tool == .number {return (startPoint,0)}
        if let c=controlPoint,!hasMultiAnchor {
            let p=CGPoint(x:(startPoint.x+2*c.x+endPoint.x)/4,y:(startPoint.y+2*c.y+endPoint.y)/4)
            return (p,atan2(endPoint.y-startPoint.y,endPoint.x-startPoint.x))
        }
        let pts=waypoints
        let segments=zip(pts,pts.dropFirst()).map{($0,$1,hypot($0.x-$1.x,$0.y-$1.y))}
        var half=segments.reduce(CGFloat(0)){$0+$1.2}/2
        for (a,b,d) in segments where d>0 {
            if half<=d {
                let t=half/d
                return (.init(x:a.x+t*(b.x-a.x),y:a.y+t*(b.y-a.y)),atan2(b.y-a.y,b.x-a.x))
            }
            half-=d
        }
        return (shapeCenter,0)
    }

    struct Caption {
        let center:CGPoint
        let angle:CGFloat
        let size:CGSize
        let text:NSAttributedString
        let fill:NSColor?
        var localRect:CGRect {.init(x:-size.width/2,y:-size.height/2,width:size.width,height:size.height)}
        func contains(_ p:CGPoint)->Bool{
            let dx=p.x-center.x,dy=p.y-center.y
            return localRect.insetBy(dx:-3,dy:-3).contains(.init(x:dx*cos(angle)+dy*sin(angle),y:dy*cos(angle)-dx*sin(angle)))
        }
        func draw(){
            NSGraphicsContext.saveGraphicsState()
            defer{NSGraphicsContext.restoreGraphicsState()}
            let transform=NSAffineTransform()
            transform.translateX(by:center.x,yBy:center.y);transform.rotate(byRadians:angle);transform.concat()
            if let fill {
                let box=NSBezierPath(roundedRect:localRect,xRadius:min(8,size.height*0.28),yRadius:min(8,size.height*0.28))
                fill.setFill();box.fill()
                NSColor.black.withAlphaComponent(0.11).setStroke();box.lineWidth=0.75;box.stroke()
            }
            text.draw(with:localRect.insetBy(dx:7,dy:3),options:[.usesLineFragmentOrigin,.usesFontLeading,.truncatesLastVisibleLine])
        }
    }

    func noteLayout() -> Caption? {
        guard let d=details,[AnnotationTool.arrow,.number,.line].contains(tool),!d.note.isEmpty else{return nil}
        let points=d.size>0 ? min(120,max(7,d.size)) : max(13,min(42,strokeWidth*2+11))
        var f=NSFont(name:d.fontName,size:points) ?? .systemFont(ofSize:points)
        var traits:NSFontTraitMask=[]
        if d.bold{traits.insert(.boldFontMask)}
        if d.italic{traits.insert(.italicFontMask)}
        if !traits.isEmpty {f=NSFontManager.shared.convert(f,toHaveTrait:traits)}
        let ink:NSColor,background:NSColor?
        switch d.backing {
        case .white:ink=color;background = .white
        case .tinted:ink = .white;background=color.withAlphaComponent(1)
        case .clear:ink=color;background=nil
        case .custom:ink=PinColor(d.foreground)?.color ?? .white;background=PinColor(d.background)?.color ?? color
        }
        let paragraph=NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        paragraph.alignment = .center
        var attributes:[NSAttributedString.Key:Any]=[.font:f,.foregroundColor:ink,.paragraphStyle:paragraph]
        if d.italic && !NSFontManager.shared.traits(of:f).contains(.italicFontMask){attributes[.obliqueness]=0.18}
        let text=NSAttributedString(string:String(d.note.prefix(1200)),attributes:attributes)
        let b=text.boundingRect(with:.init(width:max(360,points*22),height:points*12),options:[.usesLineFragmentOrigin,.usesFontLeading])
        let size=CGSize(width:ceil(b.width)+15,height:ceil(b.height)+7)
        var (c,angle)=captionBase
        if tool == .number {c.x+=8+strokeWidth*3+size.width/2+14}
        c.x+=d.offset.x;c.y+=d.offset.y
        if !d.follow {angle=0}
        if angle > .pi/2{angle -= .pi}
        if angle < -.pi/2{angle += .pi}
        return Caption(center:c,angle:angle,size:size,text:text,fill:background)
    }

    /// Draw the guide behind the marker, then the note after the marker.
    func drawGuide(_ note:Caption) {
        guard let d=details,d.leader else{return}
        let a=captionBase.0,b=note.center
        let x=b.x-a.x,y=b.y-a.y,distance=hypot(x,y)
        guard distance>1 else{return}
        let angle=atan2(y,x)-note.angle
        let gap=min(note.size.width/(2*max(0.001,abs(cos(angle)))),note.size.height/(2*max(0.001,abs(sin(angle)))))
        let r=tool == .number ? 8+strokeWidth*3:0
        guard distance>r+gap+2 else{return}
        let p=NSBezierPath()
        p.move(to:.init(x:a.x+x*r/distance,y:a.y+y*r/distance))
        p.line(to:.init(x:b.x-x*gap/distance,y:b.y-y*gap/distance))
        p.lineWidth=max(1,min(strokeWidth,2));color.setStroke();p.stroke()
    }
    var textPointerEnd:CGPoint? {
        guard tool == .text,let delta=details?.pointer else{return nil}
        let center=shapeCenter
        return .init(x:center.x+delta.x,y:center.y+delta.y)
    }
    func drawTextPointer(){
        guard let end=textPointerEnd else{return}
        let center=shapeCenter,rect=boundingRect
        let x=end.x-center.x,y=end.y-center.y,d=hypot(x,y)
        let t=min(rect.width/2/max(abs(x),0.001),rect.height/2/max(abs(y),0.001))
        guard t<1,d*(1-t)>4 else{return}
        let p=Annotation(tool:.arrow,startPoint:.init(x:center.x+t*x,y:center.y+t*y),endPoint:end,
                         color:color,strokeWidth:min(8,max(1.5,fontSize/9)))
        p.arrowStyle = .single
        p.draw(in:NSGraphicsContext.current!)
    }
}

extension Annotation {
    func drawBadge(_ d:AnnotationDetails,number:Int,radius:CGFloat) {
        let r=max(2,radius),a=startPoint
        let box=CGRect(x:a.x-r,y:a.y-r,width:2*r,height:2*r)
        let fill=d.badge != .plain && d.badge != .ring
        let shape=d.badge == .square ? NSBezierPath(roundedRect:box,xRadius:r*0.32,yRadius:r*0.32) : NSBezierPath(ovalIn:box)
        let dx=endPoint.x-a.x,dy=endPoint.y-a.y,length=hypot(dx,dy)
        if length>r+2 {
            let distance=r+1
            let p=CGPoint(x:a.x+dx*distance/length,y:a.y+dy*distance/length)
            let arrow=Annotation(tool:.arrow,startPoint:p,endPoint:endPoint,color:color,strokeWidth:max(0.75,min(18,r*0.19*(d.pointerScale ?? 1))))
            arrow.arrowStyle = .single
            if let current=NSGraphicsContext.current {arrow.draw(in:current)}
        }
        if d.badge != .plain {
            if let outlineColor {
                outlineColor.setStroke();shape.lineWidth=max(2,0.16*r)+4;shape.stroke()
            }
            if fill {color.setFill();shape.fill()}
            if d.badge == .outlined || d.badge == .ring {
                (d.badge == .ring ? color: outlineColor ?? .white).setStroke()
                shape.lineWidth=max(2,r*0.13);shape.stroke()
            }
        }
        let ink:NSColor
        if !fill {ink=color}
        else if !d.badgeInk.isEmpty,let tone=PinColor(d.badgeInk){ink=tone.color}
        else if let c=color.usingColorSpace(.sRGB) {
            let luminance=0.299*c.redComponent+0.587*c.greenComponent+0.114*c.blueComponent
            ink=luminance>0.6 ? .black:.white
        }else{ink = .white}
        let text=numberFormat.format(number) as NSString
        let pts=r*1.12*(d.badgeScale ?? 1)
        let measured=text.size(withAttributes:[.font:NSFont.boldSystemFont(ofSize:pts)])
        let font=NSFont.boldSystemFont(ofSize:min(pts,pts*1.66*r/max(1,measured.width)))
        let attrs:[NSAttributedString.Key:Any]=[.font:font,.foregroundColor:ink]
        let bounds=text.size(withAttributes:attrs)
        text.draw(at:.init(x:a.x-bounds.width/2,y:a.y-bounds.height/2),withAttributes:attrs)
    }

    func lensPath(_ frame:CGRect)->NSBezierPath{
        if details?.squareLens==true{
            let radius=min(8,max(0,min(frame.width,frame.height)*0.13))
            return NSBezierPath(roundedRect:frame,xRadius:radius,yRadius:radius)
        }
        return NSBezierPath(ovalIn:frame)
    }

    func drawLensConnection(from a:CGPoint,to b:CGPoint,small:CGFloat,large:CGFloat,color:NSColor,width:CGFloat){
        let d=layerStyle
        let x=b.x-a.x,y=b.y-a.y,length=hypot(x,y)
        guard length>small+large, d.connector != .hidden else{return}
        let ux=x/length,uy=y/length
        let path=NSBezierPath()
        path.lineWidth=width;path.lineCapStyle = .round;color.setStroke()
        if d.connector == .dashed {path.setLineDash([width*2,width*2.4],count:2,phase:0)}
        if d.connector == .tangent {
            let projection=(small-large)/length
            let other=sqrt(max(0,1-projection*projection))
            for sign:CGFloat in [-1,1]{
                let dx=projection*ux-uy*other*sign,dy=projection*uy+ux*other*sign
                let ratio=d.squareLens ? 1/max(0.001,abs(dx),abs(dy)):1
                path.move(to:.init(x:a.x+dx*small*ratio,y:a.y+dy*small*ratio))
                path.line(to:.init(x:b.x+dx*large*ratio,y:b.y+dy*large*ratio))
            }
        } else {
            let ratio=d.squareLens ? 1/max(0.001,abs(ux),abs(uy)):1
            guard length>(small+large)*ratio else{return}
            path.move(to:.init(x:a.x+ux*small*ratio,y:a.y+uy*small*ratio))
            path.line(to:.init(x:b.x-ux*large*ratio,y:b.y-uy*large*ratio))
        }
        path.stroke()
    }
}

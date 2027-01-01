import AppKit
import SwiftUI

/// An eraser cuts only the annotation layers that existed when it was used.
/// A layer keeps its own copy so moving or undoing a mark moves its cuts too.
struct EraseArea:Codable {
    var id=UUID()
    var path:[CGPoint]
    var width:CGFloat
    var rect:Bool
    var valid:Bool { !path.isEmpty && width.isFinite && width>0 && width<=1000 && path.allSatisfy{$0.x.isFinite && $0.y.isFinite && abs($0.x)<2_000_000 && abs($0.y)<2_000_000} }
    var outline:CGPath {
        guard let a=path.first,let b=path.last else {return CGMutablePath()}
        if rect {return CGPath(rect:CGRect(x:min(a.x,b.x),y:min(a.y,b.y),width:abs(a.x-b.x),height:abs(a.y-b.y)),transform:nil)}
        if path.count==1 || path.allSatisfy({$0==a}) {
            return CGPath(ellipseIn:CGRect(x:a.x-width/2,y:a.y-width/2,width:width,height:width),transform:nil)
        }
        let stroke=CGMutablePath();stroke.move(to:a)
        for p in path.dropFirst(){stroke.addLine(to:p)}
        return stroke.copy(strokingWithWidth:width,lineCap:.round,lineJoin:.round,miterLimit:3).normalized(using:.winding)
    }
    func moved(_ dx:CGFloat,_ dy:CGFloat)->Self {
        var out=self;out.path=path.map{CGPoint(x:$0.x+dx,y:$0.y+dy)};return out
    }
    static func apply(_ cuts:[EraseArea],to ctx:CGContext){
        let limit=ctx.boundingBoxOfClipPath.insetBy(dx:-2,dy:-2)
        guard !limit.isEmpty && !limit.isInfinite else {return}
        for cut in cuts {
            let path=cut.outline
            if !path.boundingBoxOfPath.intersects(limit){continue}
            ctx.beginPath();ctx.addRect(limit);ctx.addPath(path);ctx.clip(using:.evenOdd)
        }
    }
}
struct LinkStyle:Codable,Equatable {
    enum Mode:String,Codable,CaseIterable {case angular="折线",curve="曲线",wave="波浪线",filled="填充"}
    var mode:Mode = .angular
    var startArrow=false
    var endArrow=false
    static var current:Self{
        get{UserDefaults.standard.data(forKey:"loomLinks").flatMap{try? JSONDecoder().decode(Self.self,from:$0)} ?? Self()}
        set{UserDefaults.standard.set(try? JSONEncoder().encode(newValue),forKey:"loomLinks")}
    }
    func trace(_ points:[CGPoint])->NSBezierPath{
        let p=NSBezierPath()
        guard let first=points.first else{return p}
        p.move(to:first)
        for (i,v) in points.enumerated().dropFirst() {
            let a=points[i-1],b=v
            switch mode {
            case .curve:
                let prev=points[max(0,i-2)],next=points[min(points.count-1,i+1)]
                p.curve(to:v,controlPoint1:CGPoint(x:a.x+(b.x-prev.x)/6,y:a.y+(b.y-prev.y)/6),
                        controlPoint2:CGPoint(x:b.x-(next.x-a.x)/6,y:b.y-(next.y-a.y)/6))
            case .wave:
                let dx=b.x-a.x,dy=b.y-a.y,d=hypot(dx,dy)
                if d<1 {p.line(to:v);continue}
                let cycles=max(1,Int((d/16).rounded())),count=min(20_000,cycles*12)
                for t in 1...count {
                    let f=CGFloat(t)/CGFloat(count)
                    let offset=sin(f*2*CGFloat.pi*CGFloat(cycles))*min(3,d/5)
                    p.line(to:CGPoint(x:a.x+f*dx-offset*dy/d,y:a.y+f*dy+offset*dx/d))
                }
            default:p.line(to:v)
            }
        }
        if mode == .filled && points.count>=3 {p.close()}
        return p
    }
    func paint(_ annotation:Annotation){
        let points=annotation.waypoints
        guard points.count>=2 else{return}
        let p=trace(points)
        p.lineWidth=annotation.strokeWidth;p.lineCapStyle = .round;p.lineJoinStyle = .round
        let info=annotation.color
        if mode == .filled {info.withAlphaComponent(info.alphaComponent*0.32).setFill();p.fill()}
        annotation.lineStyle.apply(to:p)
        if let border=annotation.outlineColor{p.lineWidth+=5;border.setStroke();p.stroke();p.lineWidth-=5}
        info.setStroke();p.stroke()
        func head(_ tip:CGPoint,_ from:CGPoint){
            let rad=atan2(tip.y-from.y,tip.x-from.x)
            let length=max(10,annotation.strokeWidth*3.4)
            let arrow=NSBezierPath()
            for dir in [-1.0,1.0]{
                let angle=rad+dir*0.5
                arrow.move(to:tip);arrow.line(to:.init(x:tip.x-length*cos(angle),y:tip.y-length*sin(angle)))
            }
            arrow.lineWidth=annotation.strokeWidth;arrow.lineCapStyle = .round;arrow.stroke()
        }
        if startArrow {head(points[0],points[1])}
        if endArrow {head(points[points.count-1],points[points.count-2])}
    }
}
struct Watermark:Codable,Equatable {
    enum Alignment:String,Codable,CaseIterable {
        case tiles="平铺",center="居中",topLeft="左上",topRight="右上",bottomLeft="左下",bottomRight="右下"
    }
    var text="内部资料  $yyyy-MM-dd$"
    var layout:Alignment = .tiles
    var font="PingFang SC"
    var size=22.0
    var bold=false
    var opacity=0.22
    var angle = -28.0
    var pitchX=94.0
    var pitchY=66.0
    var inset=24.0
    var outline=false
    var color="#284062"
    var created=Date()
    static var current:Self {
        get{UserDefaults.standard.data(forKey:"loomWatermark").flatMap{try? JSONDecoder().decode(Self.self,from:$0)} ?? Self()}
        set{UserDefaults.standard.set(try? JSONEncoder().encode(newValue),forKey:"loomWatermark")}
    }
    var renderedText:String{
        var result=String(text.prefix(1500))
        guard let regex=try? NSRegularExpression(pattern:#"\$([a-zA-Z0-9 \-/:.,年月日时分秒]{1,45})\$"#) else{return result}
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"zh_CN")
        let matches=regex.matches(in:result,range:NSRange(location:0,length:(result as NSString).length))
        for m in matches.reversed(){
            guard let r=Range(m.range(at:1),in:result),let token=Range(m.range,in:result) else{continue}
            formatter.dateFormat=String(result[r])
            result.replaceSubrange(token,with:formatter.string(from:created))
        }
        return result
    }
    func paint(in area:CGRect) {
        guard area.width>0,area.height>0,!area.isInfinite,!area.isNull else{return}
        let label=renderedText
        guard !label.isEmpty else {return}
        let pt=max(5,min(300,size))
        let original=NSFont(name:font,size:pt) ?? NSFont.systemFont(ofSize:pt)
        let type=bold ? NSFontManager.shared.convert(original,toHaveTrait:.boldFontMask):original
        let ink=(PinColor(color)?.color ?? .black).withAlphaComponent(min(1,max(0.01,opacity)))
        var attributes:[NSAttributedString.Key:Any]=[.font:type,.foregroundColor:ink]
        if outline{attributes[.strokeColor]=NSColor.white.withAlphaComponent(min(1,max(0.01,opacity)));attributes[.strokeWidth] = -3}
        let string=NSAttributedString(string:label,attributes:attributes)
        let s=string.size()
        NSGraphicsContext.saveGraphicsState()
        defer{NSGraphicsContext.restoreGraphicsState()}
        NSBezierPath(rect:area).addClip()
        let transform=NSAffineTransform()
        transform.translateX(by:area.midX,yBy:area.midY)
        transform.rotate(byDegrees:min(360,max(-360,-angle)))
        transform.concat()
        if layout == .tiles {
            let radius=hypot(area.width,area.height)/2
            let dx=max(18,s.width+min(2000,max(0,pitchX))),dy=max(12,s.height+min(2000,max(0,pitchY)))
            guard radius.isFinite,radius<1_000_000 else{return}
            let cols=Int(ceil(radius/dx))+1,rows=Int(ceil(radius/dy))+1
            var total=0
            for row in -rows...rows {
                for col in -cols...cols {
                    let offset=row%2==0 ? 0:dx*0.5
                    let frame=CGRect(x:CGFloat(col)*dx-s.width*0.5+offset,y:CGFloat(row)*dy-s.height/2,width:s.width,height:s.height)
                    if NSGraphicsContext.current?.cgContext.boundingBoxOfClipPath.intersects(frame)==true {
                        string.draw(at:frame.origin);total+=1
                        if total>=35_000{return}
                    }
                }
            }
        }else {
            let rad=angle*Double.pi/180
            let a=abs(cos(rad)),b=abs(sin(rad))
            let padX=min(area.width/2,inset+(a*s.width+b*s.height)/2)
            let padY=min(area.height/2,inset+(b*s.width+a*s.height)/2)
            var center=CGPoint.zero
            if layout != .center{
                center.x=([.topLeft,.bottomLeft].contains(layout) ? -1:1)*(area.width/2-padX)
                center.y=([.bottomLeft,.bottomRight].contains(layout) ? -1:1)*(area.height/2-padY)
            }
            let inverse=NSAffineTransform();inverse.rotate(byDegrees:angle)
            let p=inverse.transform(center)
            string.draw(at:.init(x:p.x-s.width/2,y:p.y-s.height/2))
        }
    }
    func layer(_ rect:CGRect)->Annotation {
        let a=Annotation(tool:.stamp,startPoint:rect.origin,endPoint:CGPoint(x:rect.maxX,y:rect.maxY),color:.clear,strokeWidth:0)
        a.watermark=self;return a
    }
}

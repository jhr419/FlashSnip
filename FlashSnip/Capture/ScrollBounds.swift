import AppKit

/// Offsets use the final upright frame's coordinate system, measured from top/left.
struct ScrollBounds:Equatable {
    var start:Int?
    var end:Int?
    private(set) var length=0
    private(set) var viewport:Range<Int> = 0..<0
    var kept:Range<Int> {
        let a=min(max(0,start ?? 0),max(0,length-1))
        let b=min(length,end ?? length)
        return a..<max(a,b)
    }
    mutating func update(length total:Int,range:Range<Int>,reversed:Bool,automatic:Bool) {
        let previous=viewport
        let diff=max(0,total-length)
        if reversed && diff>0 {
            if let start { self.start=start+diff }
            if let end { self.end=end+diff }
        }
        length=total
        viewport=range.clamped(to:0..<max(0,total))
        guard !viewport.isEmpty else{return}
        if reversed {
            if let start,range.lowerBound<start {self.start=range.lowerBound==0 ? nil:range.lowerBound}
            if automatic && range.lowerBound>previous.lowerBound && !previous.isEmpty {mark(begin:true)}
        }else{
            if let end,range.upperBound>end {self.end=range.upperBound==total ? nil:range.upperBound}
            if automatic && range.upperBound<previous.upperBound && !previous.isEmpty {mark(begin:false)}
        }
    }
    mutating func mark(begin:Bool){
        guard !viewport.isEmpty else{return}
        if begin{
            start=viewport.lowerBound
            if let end, end<=viewport.lowerBound{self.end=nil}
        }else{
            end=viewport.upperBound
            if let start,start>=viewport.upperBound{self.start=nil}
        }
    }
    mutating func reset(){start=nil;end=nil}
    func fraction(horizontal:Bool)->CGRect?{
        let k=kept,v=viewport.clamped(to:k)
        guard !k.isEmpty,!v.isEmpty else{return nil}
        let a=CGFloat(v.lowerBound-k.lowerBound)/CGFloat(k.count)
        let n=CGFloat(v.count)/CGFloat(k.count)
        return horizontal ? CGRect(x:a,y:0,width:n,height:1):CGRect(x:0,y:a,width:1,height:n)
    }
    func crop(_ cg:CGImage,horizontal:Bool)->CGImage{
        let k=kept
        guard length>0,!k.isEmpty,k.count<length else{return cg}
        let full=horizontal ? cg.width:cg.height
        let p=CGFloat(full)/CGFloat(length)
        let a=Int((CGFloat(k.lowerBound)*p).rounded()),b=Int((CGFloat(k.upperBound)*p).rounded())
        guard a>=0,b<=full,b>a else{return cg}
        let crop=horizontal ? CGRect(x:a,y:0,width:b-a,height:cg.height):CGRect(x:0,y:a,width:cg.width,height:b-a)
        guard let result=cg.cropping(to:crop) else{return cg}
        // A CGImage subimage can retain the entire parent with its old row stride.
        // Normalize the stride before the image leaves the capture pipeline.
        guard let ctx=CGContext(data:nil,width:result.width,height:result.height,bitsPerComponent:8,bytesPerRow:result.width*4,space:result.colorSpace ?? CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) else{return result}
        ctx.draw(result,in:CGRect(x:0,y:0,width:result.width,height:result.height))
        return ctx.makeImage() ?? result
    }
}

extension ScrollCaptureStitcher {
    nonisolated static func reflected(_ cg:CGImage,axis:ScrollAxis)->CGImage? {
        let width=cg.width,height=cg.height
        guard let context=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:width*4,space:cg.colorSpace ?? CGColorSpace(name:CGColorSpace.sRGB)!,bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue|CGBitmapInfo.byteOrder32Little.rawValue) else{return nil}
        context.interpolationQuality = .none
        if axis == .horizontal {context.translateBy(x:CGFloat(width),y:0);context.scaleBy(x:-1,y:1)}
        else {context.translateBy(x:0,y:CGFloat(height));context.scaleBy(x:1,y:-1)}
        context.draw(cg,in:CGRect(x:0,y:0,width:width,height:height))
        return context.makeImage()
    }
}

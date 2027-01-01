import SwiftUI
import AppKit

/// Coordinates here are normalized Vision coordinates. Keeping them in the
/// document frame allows zooming and panning after making a selection.
struct ReadingFocus: Equatable {
    var chosen=""
    var boxes=[CGRect]()
    var fromImage=false

    static func piece(_ line:OCRTextObservation,range:Range<Int>) -> CGRect {
        let bounds=line.boundingBox
        let n=max(1,line.text.count)
        func at(_ i:Int)->CGFloat {
            if let edges=line.selectionEdges,edges.count==n+1,edges.indices.contains(i){return edges[i]}
            return CGFloat(i)/CGFloat(n)
        }
        let start=at(range.lowerBound),ratio=at(range.upperBound)-start
        if line.isVertical {
            return CGRect(x:bounds.minX,y:bounds.maxY-(start+ratio)*bounds.height,width:bounds.width,height:bounds.height*ratio)
        }
        return CGRect(x:bounds.minX+bounds.width*start,y:bounds.minY,width:bounds.width*ratio,height:bounds.height)
    }
    static func index(_ point:CGPoint,in lines:[OCRTextObservation],nearest:Bool=false)->Int?{
        var best: CGFloat = .greatestFiniteMagnitude
        var result:Int?
        for (i,line) in lines.enumerated(){
            let b=line.boundingBox
            if b.contains(point){return i}
            let dx=max(b.minX-point.x,0,point.x-b.maxX)
            let dy=max(b.minY-point.y,0,point.y-b.maxY)
            let d=dx*dx+dy*dy
            if (nearest || d<0.00006) && d<best{best=d;result=i}
        }
        return result
    }
    static func letter(_ point:CGPoint,in line:OCRTextObservation)->Int{
        let b=line.boundingBox
        let fraction=line.isVertical ? (b.maxY-point.y)/max(0.0001,b.height):(point.x-b.minX)/max(0.0001,b.width)
        if let edges=line.selectionEdges,edges.count==line.text.count+1,edges.count>1{
            var lo=0,hi=edges.count-1
            while hi-lo>1{
                let m=(hi+lo)/2
                if fraction<edges[m]{hi=m}else{lo=m}
            }
            return lo
        }
        return min(max(0,line.text.count-1),Int(floor(max(0,min(1,fraction))*CGFloat(line.text.count))))
    }
    static func drag(_ first:CGPoint,to last:CGPoint,in lines:[OCRTextObservation],whole:Bool=false)->Self{
        guard let i=index(first,in:lines),let j=index(last,in:lines,nearest:true) else{return Self()}
        let a=min(i,j),b=max(i,j)
        let x=letter(first,in:lines[i]),y=letter(last,in:lines[j])
        let start=i==j ? min(x,y):i<j ? x:y
        let end=i==j ? max(x,y):i<j ? y:x
        var result=Self(fromImage:true),slices=[String]()
        for row in a...b{
            let line=lines[row],text=line.text
            let l=whole || row>a ? 0:start,r=whole || row<b ? text.count:end+1
            guard l<r && l>=0 && r<=text.count else{continue}
            slices.append(String(text.dropFirst(l).prefix(r-l)))
            result.boxes.append(piece(line,range:l..<r))
        }
        result.chosen=slices.joined(separator:"\n")
        return result
    }
    /// Match ignoring whitespace and punctuation, so an inserted line break
    /// or a switch to Chinese punctuation doesn't sever the image link.
    static func typed(_ selection:NSRange,text:String,lines:[OCRTextObservation])->Self{
        guard selection.length>0,let range=Range(selection,in:text) else{return Self()}
        var result=Self(chosen:String(text[range]))
        guard !lines.isEmpty else{return result}
        func clean(_ c:Character)->Bool{!c.isWhitespace && !c.isPunctuation}
        let needle=String(result.chosen.filter(clean))
        guard !needle.isEmpty else{return result}
        var normalized=""
        var markers=[(Int,Int)]()
        for (i,line) in lines.enumerated(){
            for (j,c) in line.text.enumerated() where clean(c){normalized.append(c);markers.append((i,j))}
        }
        // Prefer the same relative position when a word occurs several times.
        let offset=text[..<range.lowerBound].filter(clean).count
        let pivot=normalized.index(normalized.startIndex,offsetBy:min(normalized.count,offset))
        let before=normalized.range(of:needle,options:[.backwards,.caseInsensitive],range:normalized.startIndex..<(normalized.index(pivot,offsetBy:max(0,needle.count-1),limitedBy:normalized.endIndex) ?? normalized.endIndex))
        let after=normalized.range(of:needle,options:.caseInsensitive,range:pivot..<normalized.endIndex)
        let candidate=[before,after].compactMap{$0}.min{abs(normalized.distance(from:pivot,to:$0.lowerBound))<abs(normalized.distance(from:pivot,to:$1.lowerBound))}
        guard let hit=candidate ?? normalized.range(of:needle,options:.caseInsensitive) else{return result}
        let start=normalized.distance(from:normalized.startIndex,to:hit.lowerBound)
        let end=normalized.distance(from:normalized.startIndex,to:hit.upperBound)
        guard start>=0 && end<=markers.count && end>start else{return result}
        var used=[Int:ClosedRange<Int>]()
        for (row,column) in markers[start..<end]{
            used[row]=(used[row]?.lowerBound ?? column)...column
        }
        for row in used.keys.sorted(){
            if let span=used[row] {result.boxes.append(piece(lines[row],range:span.lowerBound..<(span.upperBound+1)))}
        }
        return result
    }
    static func frame(image:CGSize,in view:CGSize,zoom:CGFloat,offset:CGSize)->CGRect {
        let scale=min(max(1,view.width-28)/max(1,image.width),max(1,view.height-28)/max(1,image.height))*zoom
        let w=image.width*scale,h=image.height*scale
        return CGRect(x:(view.width-w)/2+offset.width,y:(view.height-h)/2+offset.height,width:w,height:h)
    }
    static func point(_ point:CGPoint,in rect:CGRect)->CGPoint{
        .init(x:(point.x-rect.minX)/max(1,rect.width),y:1-(point.y-rect.minY)/max(1,rect.height))
    }
    static func display(_ r:CGRect,in frame:CGRect)->CGRect{
        .init(x:frame.minX+r.minX*frame.width,y:frame.minY+(1-r.maxY)*frame.height,width:r.width*frame.width,height:r.height*frame.height)
    }
}

final class RecognitionTextView:NSTextView {
    weak var reader:ReadingSession?
    override func copy(_ sender:Any?){
        if let reader,reader.mode == .text{reader.copyResult()}else{super.copy(sender)}
    }
    override func validateUserInterfaceItem(_ item:any NSValidatedUserInterfaceItem)->Bool{
        if item.action == #selector(copy(_:)),reader?.mode == .text{return !string.isEmpty}
        return super.validateUserInterfaceItem(item)
    }
}

struct RecognitionEditor:NSViewRepresentable{
    @ObservedObject var model:ReadingSession
    var translationSide:Bool?=nil
    var content:String{
        guard let side=translationSide else{return model.text}
        return side ? model.translation:model.sourceTranscript
    }
    final class Coordinator:NSObject,NSTextViewDelegate{
        var model:ReadingSession
        var updating=false
        let side:Bool?
        init(_ model:ReadingSession,side:Bool?){self.model=model;self.side=side}
        func textDidChange(_ notification:Notification){
            guard !updating,let view=notification.object as? NSTextView else{return}
            if let side{
                if side{model.translation=view.string;model.translatedFocus=ReadingFocus()}
                else{model.editSource(view.string)}
            }else{model.text=view.string;model.focus=ReadingFocus();model.copiedFromPanel=false}
        }
        func textViewDidChangeSelection(_ notification:Notification){
            guard !updating,let view=notification.object as? NSTextView else{return}
            if let side{model.selectInTranslation(view.selectedRange(),target:side,text:view.string)}
            else{model.focus = ReadingFocus.typed(view.selectedRange(),text:view.string,lines:model.lines)}
        }
    }
    func makeCoordinator()->Coordinator{Coordinator(model,side:translationSide)}
    func makeNSView(context:Context)->NSScrollView{
        let scroll=NSScrollView()
        scroll.hasVerticalScroller=true;scroll.autohidesScrollers=true
        let view=RecognitionTextView(frame:.zero)
        view.isRichText=false;view.isEditable=true;view.isSelectable=true
        view.isAutomaticQuoteSubstitutionEnabled=false;view.isAutomaticDashSubstitutionEnabled=false
        view.isAutomaticSpellingCorrectionEnabled=false
        view.allowsUndo=true;view.isVerticallyResizable=true;view.isHorizontallyResizable=false
        view.minSize = .zero;view.maxSize=CGSize(width:CGFloat.greatestFiniteMagnitude,height:CGFloat.greatestFiniteMagnitude)
        view.autoresizingMask = .width
        view.textContainer?.containerSize=CGSize(width:0,height:CGFloat.greatestFiniteMagnitude)
        view.textContainer?.widthTracksTextView=true
        view.textContainerInset=CGSize(width:12,height:14)
        let style=NSMutableParagraphStyle();style.lineSpacing=5;view.defaultParagraphStyle=style
        view.font = .systemFont(ofSize:model.fontSize);view.textColor = .textColor
        view.string=content;view.delegate=context.coordinator;view.reader=model
        scroll.documentView=view;if translationSide==nil{model.editor=view}
        return scroll
    }
    func updateNSView(_ scroll:NSScrollView,context:Context){
        guard let view=scroll.documentView as? RecognitionTextView else{return}
        context.coordinator.updating=true;defer{context.coordinator.updating=false}
        if view.string != content && !view.hasMarkedText(){view.string=content}
        if view.font?.pointSize != model.fontSize {view.font = .systemFont(ofSize:model.fontSize)}
        if translationSide==nil && model.focus.fromImage && view.selectedRange().length>0{view.setSelectedRange(.init(location:0,length:0))}
    }
}

extension ReadingSession {
    var textToCopy:String{mode == .text && !focus.chosen.isEmpty ? focus.chosen:current}
    func copyResult(){
        guard !textToCopy.isEmpty else{return}
        let partial=mode == .text && !focus.chosen.isEmpty
        copiedFromPanel=true
        Loom.paste(textToCopy)
        if mode == .text && PinOption.flag(partial ? "loomReadingClosePartial":"loomReadingCloseFull",!partial){
            LoomWindow.active["reader-"+id.uuidString]?.window?.performClose(nil)
        }
    }
    func chooseImage(_ from:CGPoint,to:CGPoint,whole:Bool=false){
        let hit=ReadingFocus.drag(from,to:to,in:lines,whole:whole)
        if let editor{
            if editor.selectedRange().length>0{editor.setSelectedRange(.init(location:0,length:0))}
            editor.window?.makeFirstResponder(editor)
        }
        focus=hit
    }
    func pinWindow(_ top:Bool){
        LoomWindow.active["reader-"+id.uuidString]?.window?.level = top ? .floating:.normal
    }
}

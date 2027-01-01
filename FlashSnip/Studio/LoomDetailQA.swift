#if DEBUG
import AppKit
import Carbon

extension LoomQA {
    static func testDetails()async throws {
        let r=CGRect(x:0,y:0,width:820,height:460)
        let image=Loom.bitmap(r.size,scale:2){ f in
            NSColor.white.setFill();f.fill()
            let title:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:22,weight:.semibold),.foregroundColor:NSColor(calibratedWhite:0.13,alpha:1)]
            ("本周交付进度" as NSString).draw(at:.init(x:38,y:400),withAttributes:title)
            NSColor(calibratedWhite:0.88,alpha:1).setFill();CGRect(x:38,y:380,width:744,height:1).fill()
            let legend=["已完成   75%","待核对   20%","进行中     5%"]
            for i in 0..<3{
                let x=50+i*95
                (legend[i] as NSString).draw(at:CGPoint(x:x,y:84),withAttributes:[.font:NSFont.systemFont(ofSize:12,weight:.medium),.foregroundColor:NSColor.darkGray])
            }
            ("75%" as NSString).draw(at:.init(x:145,y:218),withAttributes:title)
        }!
        let v=EditorView(frame:r)
        let w=NSWindow(contentRect:r,styleMask:.borderless,backing:.buffered,defer:false)
        w.isReleasedWhenClosed=false;w.alphaValue=0;w.animationBehavior = .none;w.contentView=v
        defer{w.orderOut(nil);w.close()}
        v.screenshotImage=image;v.captureSourceImage=image;v.applySelection(r)
        v.currentTool = .select
        func event(_ kind:NSEvent.EventType,_ p:CGPoint,_ mods:NSEvent.ModifierFlags=[],clicks:Int=1)->NSEvent{
            NSEvent.mouseEvent(with:kind,location:v.convert(p,to:nil),modifierFlags:mods,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:w.windowNumber,context:nil,eventNumber:1,clickCount:clicks,pressure:1)!
        }
        func drag(_ first:CGPoint,_ last:CGPoint,shift:Bool=false)->Bool{
            let m:NSEvent.ModifierFlags=shift ? .shift:[]
            guard v.detailMouseDown(event(.leftMouseDown,first)) else{return false}
            return v.detailMoved(event(.leftMouseDragged,last,m),finish:false) && v.detailMoved(event(.leftMouseUp,last,m),finish:true)
        }
        func layer(_ tool:AnnotationTool,_ p:CGPoint,_ q:CGPoint,_ c:NSColor,_ width:CGFloat=3)->Annotation{
            Annotation(tool:tool,startPoint:p,endPoint:q,color:c,strokeWidth:width)
        }
        let blue=NSColor(srgbRed:0.09,green:0.38,blue:0.86,alpha:1)
        let shape=layer(.ellipse,.init(x:60,y:120),.init(x:280,y:340),blue)
        shape.rectFillStyle = .fill;v.annotations=[shape];v.selectAnnotations([shape])
        let center=shape.shapeCenter
        check(drag(center,.init(x:236,y:230),shift:true) && abs(shape.layerStyle.hole-0.6)<0.01,"drag centre into ring")
        check(!shape.hitTest(point:center) && shape.hitTest(point:.init(x:260,y:230)),"ring cavity hit-through")
        v.undo();check(shape.details==nil && shape.hitTest(point:center),"undo ring")
        v.redo();check(shape.layerStyle.hole>0.59,"redo ring")
        let end=shape.layerStyle.radialPoint(in:shape.boundingRect,angle:33,factor:0.73)
        let target=shape.layerStyle.radialPoint(in:shape.boundingRect,angle:303)
        check(drag(end,target) && abs(shape.layerStyle.sweep-270)<0.1,"drag opening angle")
        let start=shape.layerStyle.radialPoint(in:shape.boundingRect,angle:33)
        check(drag(start,.init(x:170,y:340)) && abs(shape.layerStyle.start-90)<0.1,"rotate sector")
        check(!shape.hitTest(point:.init(x:231,y:291),threshold:2),"sector gap hit-through")
        guard let arc=v.captureSelectedRegion(),let bits=arc.loomCG else{throw StudioError("扇形图像不可用")}
        let map=NSBitmapImageRep(cgImage:bits)
        func light(_ x:Int,_ y:Int)->Bool{(map.colorAt(x:2*x,y:2*(460-y))?.usingColorSpace(.sRGB)?.redComponent ?? 0)>0.9}
        check(light(184,215) && light(226,288) && !light(109,170),"sector, clear centre and opening in flattened export")
        shape.rotation = .pi/4
        let hole=shape.rotatedPoint(shape.layerStyle.radialPoint(in:shape.boundingRect,angle:225,factor:0.6))
        let snapped=shape.rotatedPoint(shape.layerStyle.radialPoint(in:shape.boundingRect,angle:225,factor:0.4))
        check(drag(hole,snapped,shift:true) && abs(shape.layerStyle.hole-0.4)<0.01,"resize rotated ring hole in canvas coordinates")
        v.undo();shape.rotation=0
        let number=layer(.number,.init(x:513,y:300),.init(x:513,y:300),blue,3)
        number.number=1
        v.annotations.append(number)
        var badge=AnnotationDetails()
        badge.badge = .square;badge.note="核对已完成的项目";badge.size=17
        v.editLayer(number,style:badge,number:2)
        v.undo();check(number.number==1 && number.details==nil,"undo badge style and numeric value")
        v.redo();check(number.number==2 && number.details==badge,"redo badge and attached note")
        number.number=1
        let oldCenter=number.noteLayout()!.center
        let moved=CGPoint(x:oldCenter.x+22,y:oldCenter.y-6)
        v.selectAnnotations([number])
        check(drag(oldCenter,moved) && number.noteLayout()?.center==moved && number.startPoint==CGPoint(x:513,y:300),"caption drag leaves number fixed")
        let saved=number.details
        number.move(dx:10,dy:9)
        check(number.noteLayout()?.center==CGPoint(x:moved.x+10,y:moved.y+9) && saved==number.details,"move badge keeps local caption offset")
        number.move(dx:-10,dy:-9)
        let second=shape.clone();second.details?.start=0;second.details?.sweep=70.5;second.color = .systemTeal
        let third=shape.clone();third.details?.start=72;third.details?.sweep=16.5;third.color = .systemOrange
        let arrow=layer(.arrow,.init(x:487,y:300),.init(x:263,y:212),blue,4)
        var text=AnnotationDetails()
        text.note="已交付";text.follow=true;text.backing = .tinted
        arrow.details=text
        let axis=arrow.noteLayout()!
        check(abs(axis.angle) < .pi/2 && abs(axis.angle)>0.1,"arrow comment follows direction and stays readable")
        let loupe=layer(.loupe,.init(x:324,y:53),.init(x:452,y:181),.systemOrange)
        loupe.loupeSourceRect = .init(x:188,y:72,width:39,height:39)
        loupe.loupeOutlineEnabled=true;loupe.outlineColor = .systemOrange
        var lens=AnnotationDetails();lens.squareLens=true;lens.connector = .tangent;loupe.details=lens
        loupe.sourceImage=image;loupe.sourceImageBounds=r;loupe.bakeLoupe()
        let n2=number.clone();n2.move(dx:0,dy:-76);n2.number=2;n2.color = .systemTeal;n2.details?.badge = .ring;n2.details?.note="确认待核对的清单"
        let n3=number.clone();n3.move(dx:0,dy:-152);n3.number=3;n3.color = .systemOrange;n3.details?.badge = .outlined;n3.details?.note="检查剩余的任务"
        let label=layer(.text,.init(x:500,y:40),.init(x:690,y:82),blue)
        label.fontSize=17;label.text="检查交付日期";label.textAlignment = .center
        label.attributedText=NSAttributedString(string:label.text!,attributes:[.foregroundColor:blue])
        label.textDrawRect=label.boundingRect
        check(label.reRenderTextImage(),"render text with attached pointer")
        var tip=AnnotationDetails();tip.pointer = .init(x:131,y:21);label.details=tip
        v.annotations += [second,third,arrow,loupe,n2,n3,label]
        v.selectAnnotations([label])
        check(drag(label.textPointerEnd!, .init(x:738,y:104)) && label.textPointerEnd==CGPoint(x:738,y:104),"text pointer endpoint")
        let flat=v.captureSelectedRegion()?.loomPNG
        try save("detail-canvas.png",flat)
        guard let data=AnnotationSerializer.encode(v.annotations),let restored=AnnotationSerializer.decode(data,requireAll:true) else{throw StudioError("未能恢复标注详情")}
        check(restored.map(\.details)==v.annotations.map(\.details),"project preserves sectors, badges, captions, pointers and lens shape")
        v.selectAnnotations([]);v.setAnnotations(restored)
        let reopened=v.captureSelectedRegion()?.loomPNG
        try save("detail-restored.png",reopened)
        check(flat != nil && reopened==flat,"project round trip keeps the exported image")
        v.setAnnotations([shape,label,arrow])
        func beginEdit(){
            v.textEditor.edit(label,at:1)
            v.annotations.remove(at:1)
            v.textEditor.show(in:v,at:label.textDrawRect.origin,color:blue,existingText:label.attributedText,existingFrame:label.textDrawRect,canvas:v)
        }
        beginEdit()
        v.textEditor.textView?.string="核对"
        v.commitTextFieldIfNeeded()
        check(v.annotations.count==3 && v.annotations[1]===label && label.text=="核对" && label.textPointerEnd==CGPoint(x:738,y:104),"inline re-edit preserves layer order, identity and pointer target")
        v.undo()
        check(label.text=="检查交付日期" && label.textPointerEnd==CGPoint(x:738,y:104),"undo edited callout")
        v.redo()
        check(label.text=="核对" && label.textPointerEnd==CGPoint(x:738,y:104),"redo edited callout")
        beginEdit();v.cancelTextEditing()
        check(v.annotations[1]===label && label.text=="核对","cancelling edits restores original layer index")
        beginEdit();v.textEditor.textView?.string="";v.commitTextFieldIfNeeded()
        check(v.annotations.count==2,"empty text removes the callout")
        v.undo()
        check(v.annotations[1]===label && label.text=="核对","undo clearing an existing text field")
        var custom=number.layerStyle;custom.badgeInk="#FFFFFF";custom.backing = .custom;custom.size=17
        for variant in ["detail-next","detail-next-dark"] {
            try await render(NumberPrompt(format:.han,raw:"12",start:1,style:custom,ink:blue){_,_ in},
                             size:NumberPrompt.size,name:variant)
        }
        for (item,name) in [(number,"number"),(shape,"sector"),(loupe,"loupe"),(arrow,"arrow-dark"),(label,"text")]{
            var d=item===number ? custom:item.layerStyle
            if item===arrow {d.backing = .custom;d.size=15}
            try await render(DetailOptions(layer:item,draft:d,fill:item.rectFillStyle,number:item.number ?? 1){_,_,_ in},
                             size:DetailOptions.size(item.tool),name:"detail-"+name)
        }
        check(true,"render five annotation option panels and next-number controls")
        for (title,item) in [("sector",shape),("badge",number),("comment-dark",arrow),("pointer",label),("lens",loupe)] {
            var draft=item.layerStyle
            if item===number{draft.size=17;draft.backing = .custom}
            try await render(DetailOptions(layer:item,draft:draft,fill:item.rectFillStyle,number:item.number ?? 1,commit:{_,_,_ in}),size:DetailOptions.size(item.tool),name:"details-"+title)
        }
    }
}
#endif

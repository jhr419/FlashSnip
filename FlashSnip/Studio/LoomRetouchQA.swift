#if DEBUG
import AppKit

extension LoomQA{
    static func testRetouch()async throws{
        let r=CGRect(x:0,y:0,width:500,height:280)
        func picture(_ scale:CGFloat,_ mark:Bool,_ clear:Bool=false)->NSImage{
            Loom.bitmap(r.size,scale:scale){f in
                if !clear {
                    NSColor.white.setFill();f.fill()
                    NSColor(srgbRed:0.12,green:0.24,blue:0.62,alpha:1).setFill()
                    for i in stride(from:16,to:265,by:18){CGRect(x:0,y:i,width:500,height:2).fill()}
                    for i in stride(from:24,to:488,by:44){CGRect(x:i,y:0,width:2,height:280).fill()}
                }
                if mark{
                    NSColor(srgbRed:0.98,green:0.1,blue:0.17,alpha:1).setFill()
                    CGRect(x:126,y:171,width:158,height:17).fill()
                }
            }!
        }
        let v=OverlayView(frame:r)
        let suite="local.pinloom.qa."+UUID().uuidString
        v.markInput.settings=UserDefaults(suiteName:suite)!
        defer{v.markInput.settings.removePersistentDomain(forName:suite)}
        let stroke=EraseArea(path:[.init(x:114,y:180),.init(x:302,y:180)],width:34,rect:false)
        func get(_ image:NSImage,_ x:CGFloat,_ y:CGFloat)->PinColor{
            PixelReadout.read(image,at:CGPoint(x:x,y:y),in:r)!.sample
        }
        func setup(_ image:NSImage){
            v.screenshotImage=image;v.captureSourceImage=image;v.applySelection(r)
            v.annotations=[];v.cachedCompositedImage=nil
        }
        for scale in [CGFloat(1),2]{
            let input=picture(scale,true),clean=picture(scale,false)
            setup(input)
            guard let healing=v.paintStroke(stroke,mode:.erase,level:12,swatch:.black) else{throw StudioError("修复笔触未生成")}
            v.replaceMarks([healing])
            guard let corrected=v.captureSelectedRegion() else{throw StudioError("图像修复后无法导出")}
            check(get(input,143,180).rgba[0]>0.9 && get(input,143,180).rgba[1]<0.15,"known target before healing at \(scale)x")
            let expected=[(143.0,180.0),(156.0,184.0),(190.0,179.0),(203.0,178.0),(244.0,179.0),(131.0,193.0)]
            check(expected.allSatisfy{get(corrected,$0.0,$0.1).hex==get(clean,$0.0,$0.1).hex},"repair repeats grid and removes object at \(scale)x")
            check(!healing.hitTest(point:.init(x:139,y:181)) && healing.stampImage != nil,"paint stroke is immutable via selection")
            check(get(corrected,203,70).hex==get(input,203,70).hex && get(corrected,197,205).hex==get(input,197,205).hex,"outside repair unchanged at \(scale)x")
            if scale==2 {
                try save("before-repair.png",input.loomPNG)
                try save("after-repair.png",corrected.loomPNG)
                v.undo()
                check(v.annotations.isEmpty,"undo brush stroke")
                v.redo()
                check(v.annotations.first?.brush?.id==stroke.id,"redo brush stroke")
                guard let data=AnnotationSerializer.encode(v.annotations),let restored=AnnotationSerializer.decode(data,requireAll:true) else{throw StudioError("笔触工程读取失败")}
                v.annotations=restored;v.cachedCompositedImage=nil
                let loaded=v.captureSelectedRegion()!
                check(expected.allSatisfy{get(loaded,$0.0,$0.1).hex==get(corrected,$0.0,$0.1).hex},"reopened repair stable")
            }
        }
        setup(picture(2,true,true))
        guard let a=v.paintStroke(stroke,mode:.erase,level:4,swatch:.black) else{throw StudioError("透明背景修复没有结果")}
        v.annotations=[a]
        check(get(v.captureSelectedRegion()!,133,179).rgba[3]==0,"transparency restored beneath repaired mark")
        setup(picture(2,true))
        let flood=EraseArea(path:[.init(x:0,y:110),.init(x:490,y:110)],width:480,rect:false)
        check(v.paintStroke(flood,mode:.erase,level:2,swatch:.red)==nil,"reject full coverage with no donors")
        let dot=EraseArea(path:[.init(x:50,y:50),.init(x:50,y:50)],width:18,rect:false)
        check(v.paintStroke(dot,mode:.solid,level:6,swatch:.red)==nil,"simple click does not leave an accidental censor")
        for mode in [CensorMode.pixelate,.blur,.solid]{
            let base=picture(2,true)
            setup(base)
            guard let layer=v.paintStroke(stroke,mode:mode,level:19,swatch:NSColor.black.withAlphaComponent(0.1)) else{throw StudioError("未能生成遮挡画笔")}
            v.annotations=[layer]
            let out=v.captureSelectedRegion()!
            let sample=get(out,156,184)
            check(sample.hex != get(base,156,184).hex && get(out,156,144).hex==get(base,156,144).hex,"brush \(mode.rawValue) only changes stroke")
            if mode == .solid{check(sample.hex=="#000000","opaque solid brush overrides translucent swatch")}
            try save("brush-\(mode.rawValue).png",out.loomPNG)
        }
        setup(picture(2,true))
        let window=NSWindow(contentRect:r,styleMask:[.borderless],backing:.buffered,defer:false)
        window.isReleasedWhenClosed=false;window.alphaValue=0
        window.contentView=v
        defer{window.orderOut(nil);window.close()}
        func pointer(_ kind:NSEvent.EventType,_ x:CGFloat,_ y:CGFloat,_ key:NSEvent.ModifierFlags=[])->NSEvent{
            NSEvent.mouseEvent(with:kind,location:CGPoint(x:x,y:y),modifierFlags:key,timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:window.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1)!
        }
        v.beginPaint(.erase);v.markInput.width=34
        let ok=v.markPress(pointer(.leftMouseDown,114,180)) && v.markMotion(pointer(.leftMouseDragged,164,192),drag:true) &&
            v.markMotion(pointer(.leftMouseDragged,302,180,.shift),drag:true) && v.markRelease(pointer(.leftMouseUp,302,180,.shift))
        check(ok && v.annotations.first?.brush?.path==stroke.path,"paint via real mouse handlers, Shift straightening and commit")
        v.beginPaint(.pixelate);v.markInput.power=28
        v.beginPaint(.blur);v.markInput.power=10
        v.beginPaint(.pixelate)
        check(v.markInput.power==28 && v.markInput.width==34,"brush strength separate from width and blur")
        let menu=NSMenu();v.configureBrush(menu)
        check(menu.items.contains{$0.title=="智能擦除"} && menu.items.contains{$0.title=="模糊画笔"} && menu.items.contains{$0.title=="矩形实色"},"retouch options available in drawing menu")
        v.arm(.penEraser)
        check(v.markInput.width != 34,"annotation eraser and retouch widths independent")
    }
}
#endif
